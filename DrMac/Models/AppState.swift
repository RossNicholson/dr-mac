import AppKit
import Observation
import SwiftUI

/// The screens in the sidebar
enum AppSection: String, CaseIterable, Identifiable {
    case home, scan, quarantine, history, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Checkup"
        case .scan: "Scan"
        case .quarantine: "Quarantine"
        case .history: "History"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: "stethoscope"
        case .scan: "magnifyingglass"
        case .quarantine: "cross.case.fill"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape.fill"
        }
    }

    var tint: Color {
        switch self {
        case .home: AppColors.mint
        case .scan: AppColors.periwinkle
        case .quarantine: AppColors.peach
        case .history: AppColors.lilac
        case .settings: AppColors.butter
        }
    }
}

/// How the Mac is doing, for the big card and the menu bar
enum Health: Equatable {
    case gettingReady
    case threats(Int)
    case outdated
    case noScanYet
    case good

    var title: String {
        switch self {
        case .gettingReady: "Getting ready"
        case .threats(let n): n == 1 ? "1 threat needs you" : "\(n) threats need you"
        case .outdated: "Definitions out of date"
        case .noScanYet: "Ready for a checkup"
        case .good: "Your Mac looks healthy"
        }
    }

    var mood: Mascot.Mood {
        switch self {
        case .gettingReady: .working
        case .threats: .worried
        case .outdated: .sleepy
        case .noScanYet: .happy
        case .good: .proud
        }
    }

    var tint: Color {
        switch self {
        case .threats: AppColors.peach
        case .outdated, .gettingReady: AppColors.butter
        case .noScanYet: AppColors.periwinkle
        case .good: AppColors.mint
        }
    }
}

@MainActor
@Observable
final class AppState {
    var section: AppSection = .home
    /// Files sent from Finder or dropped while another scan was running
    var queuedPaths: [String] = []
    /// Drives plugged in that Dr. Mac offered to check
    var offeredDrives: [ExternalDrive] = []
    @ObservationIgnored private let driveWatcher = DriveWatcher()
    /// The scan they're waiting on (its start time). When it ends they start
    /// by themselves; otherwise they wait on screen for "Scan now"
    @ObservationIgnored var queuedAfter: Date?
    var hasFullDiskAccess = Permissions.hasFullDiskAccess()
    /// "Mark all as fine" or "Quarantine all" is working through a list
    private(set) var bulkBusy = false
    private(set) var scannerLoaded = false
    let settings: AppSettings
    @ObservationIgnored let updater = SelfUpdater(app: .drMac)
    /// Opens the main window (on a screen, if given); set by AppDelegate
    @ObservationIgnored var openWindow: ((AppSection?) -> Void)?
    /// Opens the file picker and scans what's chosen. (Set by the app
    /// delegate: under SwiftUI, NSApp.delegate isn't our AppDelegate.)
    @ObservationIgnored var chooseAndScan: (() -> Void)?

    @ObservationIgnored let paths: ClamPaths
    @ObservationIgnored let daemon: ScanDaemon
    let definitions: DefinitionsModel
    let scan: ScanModel
    let quarantine: QuarantineModel
    let history: HistoryModel
    let protection: ProtectionModel
    @ObservationIgnored private(set) var scheduler: Scheduler!

    init(paths: ClamPaths = .bundled, settings: AppSettings = AppSettings()) {
        self.paths = paths
        self.settings = settings
        try? paths.makeFolders()
        daemon = ScanDaemon(paths: paths)
        definitions = DefinitionsModel(paths: paths, daemon: daemon)
        scan = ScanModel(daemon: daemon)
        quarantine = QuarantineModel(store: QuarantineStore(folder: paths.quarantine), allowStore: AllowListStore(file: paths.allowList))
        history = HistoryModel(file: paths.history)
        protection = ProtectionModel(daemon: daemon)
        scheduler = Scheduler(settings: settings) { [weak self] kind in
            guard let self, !self.scan.isRunning, self.definitions.isReady else { return false }
            self.scan.start(kind, scheduled: true)
            return true
        }
        wire()
    }

    private func wire() {
        definitions.autoUpdate = { [weak self] in self?.settings.autoUpdate ?? true }
        // Watching and "keep the scanner ready" wait for the first definitions
        definitions.onReady = { [weak self] in self?.applySettings() }
        scan.context = { [weak self] in
            guard let self else { return ScanContext() }
            let drives = self.settings.fullScanIncludesDrives ? Drives.connected().map(\.path) : []
            return ScanContext(skip: self.skipPaths, extraFullRoots: drives) { [weak self] found in
                await self?.handle(found) ?? found
            }
        }
        scan.onFinished = { [weak self] record in
            guard let self else { return }
            self.history.add(record)
            // Files sent while this scan ran get their turn now, unless the
            // user stopped it or has threats to decide on first (starting
            // would replace those results): then they wait for "Scan now"
            if !self.queuedPaths.isEmpty, self.queuedAfter == record.started {
                self.queuedAfter = nil
                if !record.cancelled, record.scannerFailed != true,
                   !record.threats.contains(where: \.needsAttention) {
                    self.scanQueued()
                }
            }
            if record.scheduled || (record.scannerFailed == true && !NSApp.isActive) { Notifier.scanFinished(record) }
            if !record.threats.isEmpty, record.scheduled || !NSApp.isActive {
                Notifier.threats(record.threats, source: record.title.lowercased())
            }
        }
        protection.ignore = { [weak self] in self?.skipPaths ?? [] }
        protection.handleThreats = { [weak self] found in await self?.handle(found) ?? found }
        protection.onDetections = { [weak self] found in
            guard let self else { return }
            let record = ScanRecord(kind: .watch, started: Date(), finished: Date(), files: found.count, bytes: 0,
                                    threats: found, errors: 0, denied: 0, cancelled: false)
            self.history.add(record)
            Notifier.threats(found, source: "a new file")
        }
        let loaded: @Sendable (Bool) -> Void = { [weak self] on in
            Task { @MainActor in self?.scannerLoaded = on }
        }
        Task { await daemon.setStateHandler(loaded) }
    }

    /// Never scanned: Dr. Mac's own folders and the user's exclusions
    var skipPaths: [String] {
        [paths.definitions.path, paths.quarantine.path] + settings.exclusions.map(FileWalker.normalise)
    }

    /// Starts everything that runs in the background
    func startServices() {
        Task { await daemon.cleanUpStale() }
        driveWatcher.start(connected: { [weak self] in self?.driveConnected($0) },
                           ejected: { [weak self] path in self?.offeredDrives.removeAll { $0.path == path } })
        definitions.startAutomaticUpdates()
        scheduler.start()
        applySettings()
    }

    func stopServices() {
        driveWatcher.stop()
        protection.stop()
        let daemon = self.daemon
        let done = DispatchSemaphore(value: 0)
        Task.detached { await daemon.stop(); done.signal() }
        _ = done.wait(timeout: .now() + 5)
    }

    /// Showing sample data (screenshots): nothing real starts
    @ObservationIgnored var isDemo = false

    /// After a settings change: scanner options, folder watching
    func applySettings() {
        guard !isDemo else { return }
        let options = settings.scannerOptions
        let keep = settings.keepScannerLoaded && definitions.isReady
        Task { await daemon.configure(options, keepLoaded: keep) }
        protection.apply(enabled: settings.watchEnabled, folders: settings.watchedFolders,
                         definitionsReady: definitions.isReady)
    }

    func refreshPermissions() {
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
    }

    var health: Health {
        if !definitions.isReady { return .gettingReady }
        let waiting = history.needsAttention.count
        if waiting > 0 { return .threats(waiting) }
        if definitions.isOutdated { return .outdated }
        if history.lastScan == nil { return .noScanYet }
        return .good
    }

    // MARK: - Threats

    /// Drops files the user trusts; quarantines the rest when that's switched
    /// on, except unwanted-app matches, which are left for the user
    func handle(_ found: [Detection]) async -> [Detection] {
        let allowed = quarantine.allowedHashes
        var result: [Detection] = []
        for var detection in found {
            if !allowed.isEmpty {
                let path = detection.path
                let hash = await Task.detached { try? QuarantineStore.sha256(of: URL(fileURLWithPath: path)) }.value
                if let hash, allowed.contains(hash) { continue }
            }
            if settings.autoQuarantine, !detection.isUnwanted {
                detection.action = quarantineAction(for: detection)
            }
            result.append(detection)
        }
        return result
    }

    private func quarantineAction(for detection: Detection) -> Detection.Action {
        do {
            let item = try quarantine.quarantine(path: detection.path, signature: detection.signature)
            return .quarantined(item.id)
        } catch {
            if !FileManager.default.fileExists(atPath: detection.path) { return .gone }
            return .couldNotMove(error.localizedDescription)
        }
    }

    /// The user chose to quarantine a threat from a results list
    func quarantine(_ detection: Detection) {
        var updated = detection
        updated.action = quarantineAction(for: detection)
        commit(updated)
    }

    /// The user says this file is fine: don't flag it again
    func allow(_ detection: Detection) {
        let hash = (try? QuarantineStore.sha256(of: URL(fileURLWithPath: detection.path))) ?? ""
        quarantine.allow(sha256: hash, name: detection.name, signature: detection.signature)
        var updated = detection
        updated.action = hash.isEmpty ? .gone : .allowed
        commit(updated)
    }

    /// "Mark all as fine": every file in the list still waiting stays where it
    /// is and isn't flagged again
    func allowAll(_ detections: [Detection]) async {
        let waiting = detections.filter(\.needsAttention)
        guard !waiting.isEmpty, !bulkBusy else { return }
        bulkBusy = true
        defer { bulkBusy = false }
        let hashed: [(Detection, String)] = await Task.detached {
            waiting.map { ($0, (try? QuarantineStore.sha256(of: URL(fileURLWithPath: $0.path))) ?? "") }
        }.value
        quarantine.allow(hashed.filter { !$0.1.isEmpty }.map {
            AllowedFile(sha256: $0.1, name: $0.0.name, signature: $0.0.signature, date: Date())
        })
        commit(hashed.map { detection, hash in
            var updated = detection
            updated.action = hash.isEmpty ? .gone : .allowed
            return updated
        })
    }

    /// "Quarantine all": moves every file in the list still waiting
    func quarantineAll(_ detections: [Detection]) async {
        let waiting = detections.filter(\.needsAttention)
        guard !waiting.isEmpty, !bulkBusy else { return }
        bulkBusy = true
        defer { bulkBusy = false }
        let store = quarantine.store
        let updated: [Detection] = await Task.detached {
            waiting.map { detection in
                var updated = detection
                do {
                    updated.action = .quarantined(try store.add(path: detection.path, signature: detection.signature).id)
                } catch {
                    updated.action = FileManager.default.fileExists(atPath: detection.path)
                        ? .couldNotMove(error.localizedDescription) : .gone
                }
                return updated
            }
        }.value
        quarantine.refresh()
        commit(updated)
    }

    /// Puts a quarantined file back, noting it on its detection too
    func restore(_ item: QuarantineItem, trust: Bool) {
        guard quarantine.restore(item, trust: trust) != nil else { return }
        markDetections(of: item, as: .restored)
    }

    func delete(_ item: QuarantineItem) {
        if quarantine.delete(item) { markDetections(of: item, as: .deleted) }
    }

    func deleteAllQuarantined() {
        markDetections(of: quarantine.deleteAll(), as: .deleted)
    }

    private func markDetections(of item: QuarantineItem, as action: Detection.Action) {
        markDetections(of: [item], as: action)
    }

    private func markDetections(of items: [QuarantineItem], as action: Detection.Action) {
        let ids = Set(items.map(\.id))
        var changed: [Detection] = []
        for record in history.records {
            for var detection in record.threats {
                if case .quarantined(let id) = detection.action, ids.contains(id) {
                    detection.action = action
                    changed.append(detection)
                }
            }
        }
        if !changed.isEmpty { commit(changed) }
    }

    private func commit(_ detection: Detection) {
        commit([detection])
    }

    private func commit(_ detections: [Detection]) {
        history.update(detections)
        scan.updateShown(detections)
    }

    /// Writes the harmless EICAR test file to a temporary folder and scans it,
    /// to show detection working end to end
    func runTest() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Dr. Mac test", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("eicar-test-file.com")
        // Kept encoded so Dr. Mac's own app file never contains the test string
        let encoded = "WDVPIVAlQEFQWzRcUFpYNTQoUF4pN0NDKTd9JEVJQ0FSLVNUQU5EQVJELUFOVElWSVJVUy1URVNULUZJTEUhJEgrSCo="
        try? Data(base64Encoded: encoded)?.write(to: file)
        section = .scan
        scan.start(.custom, paths: [file.path])
    }
}

enum Permissions {
    /// Full Disk Access can't be queried directly; the usual test is whether a
    /// file readable only with it can be opened.
    static func hasFullDiskAccess() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let probes = [
            home + "/Library/Application Support/com.apple.TCC/TCC.db",
            home + "/Library/Safari/Bookmarks.plist",
            home + "/Library/Mail",
        ]
        for path in probes where FileManager.default.fileExists(atPath: path) {
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd); return true }
            return false
        }
        return false
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Drives

extension AppState {
    func driveConnected(_ drive: ExternalDrive) {
        guard !settings.ignoredDrives.contains(drive.id) else { return }
        switch settings.driveAction {
        case .nothing:
            return
        case .scan:
            scanDropped([drive.path])
        case .ask:
            offeredDrives.removeAll { $0.id == drive.id }
            offeredDrives.append(drive)
            Notifier.driveConnected(drive)
        }
    }

    /// From the card on the Scan screen or the notification's Scan button
    func scanDrive(id: String) {
        guard let drive = offeredDrives.first(where: { $0.id == id }) else { return }
        offeredDrives.removeAll { $0.id == id }
        scanDropped([drive.path])
    }

    func dismissDrive(id: String) {
        offeredDrives.removeAll { $0.id == id }
    }

    /// "Don't ask for this drive"
    func ignoreDrive(id: String) {
        offeredDrives.removeAll { $0.id == id }
        if !settings.ignoredDrives.contains(id) { settings.ignoredDrives.append(id) }
    }
}
