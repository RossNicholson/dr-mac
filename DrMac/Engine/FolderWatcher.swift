import CoreServices
import Foundation

/// Watches folders (Downloads, Desktop…) for new or changed files and hands
/// them over once they've stopped changing, so a download is scanned when
/// it's finished rather than halfway through.
final class FolderWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.rossnicholson.DrMac.watcher")
    private var pending: [String: (size: Int64, seen: Date)] = [:]
    private var settleTimer: DispatchSourceTimer?
    /// Files already handed over, by disk identity and last change, so a
    /// renamed folder or a metadata-only change doesn't check them again
    private var handedOver = Set<FileKey>()

    private struct FileKey: Hashable {
        let device: Int32, inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int
        init(_ st: stat) {
            device = st.st_dev; inode = st.st_ino; size = st.st_size
            seconds = st.st_mtimespec.tv_sec; nanoseconds = st.st_mtimespec.tv_nsec
        }
    }
    private let ignore: [String]
    private let onFiles: @Sendable ([String]) -> Void

    /// Browsers and download tools write to these until the download is done
    static let browserTempPrefixes = [
        ".com.google.Chrome.", ".org.chromium.Chromium.", ".com.microsoft.edgemac.", ".com.brave.Browser.",
        ".company.thebrowser.Browser.", ".com.vivaldi.Vivaldi.", ".com.operasoftware.Opera.",
    ]

    static let partialExtensions: Set<String> = [
        "download", "crdownload", "part", "partial", "opdownload", "tmp", "dtapart", "aria2", "!ut", "sb-",
    ]

    init(ignore: [String], onFiles: @escaping @Sendable ([String]) -> Void) {
        self.ignore = ignore.map(FileWalker.normalise)
        self.onFiles = onFiles
    }

    deinit { stop() }

    func start(_ folders: [String]) {
        stop()
        let paths = folders.map(FileWalker.normalise).filter { FileManager.default.fileExists(atPath: $0) }
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            for i in 0..<min(count, paths.count) {
                watcher.noticed(paths[i], flags: flags[i])
            }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                                             | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        queue.sync {
            settleTimer?.cancel()
            settleTimer = nil
            pending.removeAll()
            handedOver.removeAll()
        }
    }

    /// Most files a folder that appears in one go (unzipped, moved or AirDropped
    /// in) adds to the queue; a bigger one is left to a scan
    static let folderLimit = 5000

    /// Runs on `queue`
    private func noticed(_ path: String, flags: FSEventStreamEventFlags) {
        let has = { (flag: Int) in flags & UInt32(flag) != 0 }
        // Events were lost (a burst on a busy disk): look through that folder
        let lost = has(kFSEventStreamEventFlagMustScanSubDirs) || has(kFSEventStreamEventFlagUserDropped)
            || has(kFSEventStreamEventFlagKernelDropped)
        let arrived = has(kFSEventStreamEventFlagItemCreated) || has(kFSEventStreamEventFlagItemRenamed)
        if lost || (has(kFSEventStreamEventFlagItemIsDir) && arrived) {
            // A whole folder arrived at once: its files get no events of their
            // own. (Ones already checked are skipped when they settle.) After
            // lost events, only what changed lately can be what was missed.
            let since = Date().addingTimeInterval(-15 * 60).timeIntervalSince1970
            var found = 0
            FileWalker(skip: ignore).walk([path]) { file, _ in
                if lost {
                    var st = stat()
                    guard lstat(file, &st) == 0 else { return true }
                    let changed = max(st.st_mtimespec.tv_sec, st.st_ctimespec.tv_sec, st.st_birthtimespec.tv_sec)
                    if Double(changed) < since { return true }
                }
                if Self.isWorthScanning(file, ignoring: ignore) {
                    pending[file] = (size: -1, seen: Date())
                    found += 1
                }
                return found < Self.folderLimit
            }
            if found > 0 { armTimer() }
            return
        }
        let changed = arrived || has(kFSEventStreamEventFlagItemModified) || has(kFSEventStreamEventFlagItemInodeMetaMod)
        guard has(kFSEventStreamEventFlagItemIsFile), changed, Self.isWorthScanning(path, ignoring: ignore) else { return }
        pending[path] = (size: -1, seen: Date())
        armTimer()
    }

    static func isWorthScanning(_ path: String, ignoring ignore: [String]) -> Bool {
        let name = (path as NSString).lastPathComponent
        // Finder's bookkeeping. Other hidden files are checked: malware likes
        // to hide its droppers behind a leading dot.
        if name == ".DS_Store" || name == ".localized" || name.hasPrefix("._") { return false }
        // Chrome-based browsers download into a hidden temporary file and
        // rename it when done (the finished file is checked then)
        if browserTempPrefixes.contains(where: name.hasPrefix) { return false }
        let ext = (path as NSString).pathExtension.lowercased()
        if partialExtensions.contains(ext) { return false }
        // Inside a download bundle (Safari's Name.download/ folder)
        if path.contains(".download/") || path.contains(".crdownload/") { return false }
        let normal = FileWalker.normalise(path)
        return !ignore.contains { normal == $0 || normal.hasPrefix($0 + "/") }
    }

    private func armTimer() {
        guard settleTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5)
        timer.setEventHandler { [weak self] in self?.checkSettled() }
        timer.resume()
        settleTimer = timer
    }

    /// A file is ready once its size is the same on two checks in a row
    private func checkSettled() {
        var ready: [String] = []
        for (path, last) in pending {
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
                pending[path] = nil       // gone, or not a plain file
                continue
            }
            let size = Int64(st.st_size)
            if size == last.size, Date().timeIntervalSince(last.seen) >= 1.4 {
                pending[path] = nil
                guard size > 0 else { continue }
                if handedOver.count > 100_000 { handedOver.removeAll() }
                if handedOver.insert(FileKey(st)).inserted { ready.append(path) }
            } else if size != last.size {
                pending[path] = (size: size, seen: Date())
            } else if Date().timeIntervalSince(last.seen) > 3600 {
                pending[path] = nil       // still growing after an hour: leave it to a scan
            }
        }
        if pending.isEmpty {
            settleTimer?.cancel()
            settleTimer = nil
        }
        if !ready.isEmpty { onFiles(ready) }
    }
}
