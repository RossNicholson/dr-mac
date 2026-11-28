import AppKit
import DiskArbitration

/// A disk plugged into the Mac that's worth checking: a USB stick, an
/// external SSD, a camera card. Not Time Machine backups, network shares or
/// mounted disk images (the .dmg itself is checked when it's downloaded).
struct ExternalDrive: Equatable, Identifiable, Sendable {
    let path: String
    let name: String
    /// Stays the same each time it's plugged in (empty on some old formats)
    let uuid: String

    var id: String { uuid.isEmpty ? path : uuid }
}

enum Drives {
    /// Drives connected right now
    static func connected() -> [ExternalDrive] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                         options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap(describe)
    }

    /// The drive at this mount point, or nil if it isn't one to check
    static func describe(_ url: URL) -> ExternalDrive? {
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey,
                                         .volumeIsBrowsableKey, .volumeNameKey, .volumeUUIDStringKey]
        guard url.path.hasPrefix("/Volumes/"),
              let values = try? url.resourceValues(forKeys: keys),
              values.volumeIsLocal == true,
              values.volumeIsInternal != true,
              values.volumeIsRootFileSystem != true,
              values.volumeIsBrowsable != false,
              !isTimeMachine(url.path),
              !isDiskImage(url) else { return nil }
        return ExternalDrive(path: url.path, name: values.volumeName ?? url.lastPathComponent,
                             uuid: values.volumeUUIDString ?? "")
    }

    /// Time Machine backups: huge, read-only to everyone else, and only
    /// copies of what's on the Mac anyway
    static func isTimeMachine(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix("com.apple.TimeMachine") { return true }
        let markers = ["Backups.backupdb", "backup_manifest.plist", "com.apple.TimeMachine.inheritance.plist",
                       ".com.apple.timemachine.donotpresent"]
        return markers.contains { FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent($0)) }
    }

    /// A mounted .dmg (an installer you opened), not a real disk
    static func isDiskImage(_ url: URL) -> Bool {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let description = DADiskCopyDescription(disk) as? [CFString: Any] else { return false }
        let model = description[kDADiskDescriptionDeviceModelKey] as? String ?? ""
        let link = description[kDADiskDescriptionDeviceProtocolKey] as? String ?? ""
        return model.localizedCaseInsensitiveContains("Disk Image") || link.localizedCaseInsensitiveContains("Disk Image")
            || link.localizedCaseInsensitiveContains("Virtual")
    }
}

/// Tells Dr. Mac when a drive is plugged in or ejected
@MainActor
final class DriveWatcher {
    private var observers: [NSObjectProtocol] = []

    func start(connected: @escaping @MainActor (ExternalDrive) -> Void,
               ejected: @escaping @MainActor (String) -> Void) {
        stop()
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            // Looking it up touches the disk: not on the main thread
            Task.detached(priority: .utility) {
                guard let drive = Drives.describe(url) else { return }
                await connected(drive)
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            let path = url.path
            Task { @MainActor in ejected(path) }
        })
    }

    func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
    }
}
