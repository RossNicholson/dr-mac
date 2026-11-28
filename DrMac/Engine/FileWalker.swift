import Darwin
import Foundation

/// Lists the files a scan should look at. Skips what can't hold a threat or
/// shouldn't be touched: links, empty files, iCloud files that aren't
/// downloaded (reading them would download them), Dr. Mac's own folders,
/// the system volume (read-only and sealed by Apple) and anything excluded.
struct FileWalker: Sendable {
    var skip: [String] = []

    /// Folders never worth scanning in a whole-Mac scan
    static let systemSkips: [String] = [
        "/System", "/dev", "/private/var/vm", "/private/var/db/uuidtext", "/Volumes",
        "/cores", "/.Spotlight-V100", "/.fseventsd", "/.DocumentRevisions-V100",
        "/private/var/folders",
    ]

    /// SF_DATALESS: an iCloud/File Provider placeholder whose contents aren't on the Mac
    private static let dataless: UInt32 = 0x4000_0000

    /// Calls `visit` for each file, stopping early when it returns false.
    /// Returns how many folders couldn't be opened (no permission).
    @discardableResult
    func walk(_ roots: [String], visit: (_ path: String, _ size: Int64) -> Bool) -> Int {
        var denied = 0
        // Each exclusion as written and with links resolved, so one under a
        // linked folder still matches once the walk follows the link
        let skipSet = Set(skip.map(Self.normalise).flatMap { path -> [String] in
            guard let resolved = realpath(path, nil) else { return [path] }
            defer { free(resolved) }
            return [path, String(cString: resolved)]
        })
        for root in roots {
            var root = Self.normalise(root)
            // A root that's a link (Downloads moved to another disk and linked
            // back, say) is followed; links inside are not
            if let resolved = realpath(root, nil) {
                root = String(cString: resolved)
                free(resolved)
            }
            if skipSet.contains(where: { root == $0 || root.hasPrefix($0 + "/") }) { continue }
            var st = stat()
            guard lstat(root, &st) == 0 else { continue }
            if (st.st_mode & S_IFMT) == S_IFREG {
                if Self.wanted(st) && !visit(root, Int64(st.st_size)) { return denied }
                continue
            }
            guard (st.st_mode & S_IFMT) == S_IFDIR else { continue }

            var keepGoing = true
            denied += Self.fts(root) { entry in
                let path = entry.path
                switch entry.kind {
                case .directory:
                    if skipSet.contains(path) || Self.isBundleOfNoInterest(path) { return .skipChildren }
                    return .continue
                case .file(let st):
                    guard Self.wanted(st) else { return .continue }
                    keepGoing = visit(path, Int64(st.st_size))
                    return keepGoing ? .continue : .stop
                }
            }
            if !keepGoing { break }
        }
        return denied
    }

    private static func wanted(_ st: stat) -> Bool {
        (st.st_mode & S_IFMT) == S_IFREG && st.st_size > 0 && (st.st_flags & dataless) == 0
    }

    /// Time Machine backups and photo/media libraries are huge and hold copies,
    /// not things that run
    /// A disk's own bookkeeping (Spotlight, file events, versions): private to
    /// macOS, and nothing that runs lives there
    private static let volumeBookkeeping = ["/.Spotlight-V100", "/.fseventsd", "/.DocumentRevisions-V100"]

    private static func isBundleOfNoInterest(_ path: String) -> Bool {
        volumeBookkeeping.contains(where: path.hasSuffix) || path.hasSuffix(".backupbundle") || path.hasSuffix(".sparsebundle") || path.hasSuffix("/Backups.backupdb")
            || path.hasSuffix(".photoslibrary/resources") || path.hasSuffix(".photoslibrary/originals")
    }

    static func normalise(_ path: String) -> String {
        var path = (path as NSString).expandingTildeInPath
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        // /tmp and /var are links into /private
        for link in ["/tmp", "/var", "/etc"] where path == link || path.hasPrefix(link + "/") {
            path = "/private" + path
        }
        return path
    }

    // MARK: - fts

    enum Kind { case directory, file(stat) }
    struct Entry { let path: String; let kind: Kind }
    enum Step { case `continue`, skipChildren, stop }

    /// Walks one folder with fts (fast, doesn't follow links, stays on its disk)
    private static func fts(_ root: String, _ body: (Entry) -> Step) -> Int {
        var denied = 0
        let cRoot = strdup(root)
        defer { free(cRoot) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cRoot, nil]
        guard let tree = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
        defer { fts_close(tree) }
        while let node = fts_read(tree) {
            let info = Int32(node.pointee.fts_info)
            let path = String(cString: node.pointee.fts_path)
            switch info {
            case FTS_D:
                let step = body(Entry(path: path, kind: .directory))
                if step == .skipChildren { fts_set(tree, node, FTS_SKIP) }
                if step == .stop { return denied }
            case FTS_F:
                if let st = node.pointee.fts_statp?.pointee {
                    if body(Entry(path: path, kind: .file(st))) == .stop { return denied }
                }
            case FTS_DNR, FTS_ERR:
                denied += 1
            default:
                break
            }
        }
        return denied
    }
}

extension FileWalker.Step: Equatable {}
