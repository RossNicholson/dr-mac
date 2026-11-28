import AppKit
import Foundation
import Observation
import UserNotifications

// MARK: - History

/// Past scans and detections, newest first, saved as JSON
@MainActor
@Observable
final class HistoryModel {
    private(set) var records: [ScanRecord] = []
    @ObservationIgnored private let file: URL
    static let limit = 300

    init(file: URL) {
        self.file = file
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file), let saved = try? decoder.decode([ScanRecord].self, from: data) {
            records = saved
        }
    }

    /// The newest whole scan (quick, full or custom), not a new-file check
    var lastScan: ScanRecord? { records.first { $0.kind != .watch && !$0.cancelled } }
    var lastFullScan: ScanRecord? { records.first { $0.kind == .full && !$0.cancelled } }

    /// Threats still waiting for the user, newest first
    var needsAttention: [Detection] {
        records.flatMap(\.threats).filter(\.needsAttention)
    }

    func add(_ record: ScanRecord) {
        records.insert(record, at: 0)
        if records.count > Self.limit { records.removeLast(records.count - Self.limit) }
        save()
    }

    func update(_ detection: Detection) {
        update([detection])
    }

    /// Several at once, saved once
    func update(_ detections: [Detection]) {
        let byID = Dictionary(detections.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for r in records.indices {
            for t in records[r].threats.indices {
                if let new = byID[records[r].threats[t].id] { records[r].threats[t] = new }
            }
        }
        save()
    }

    func clear() {
        records.removeAll()
        save()
    }

    /// Sample data for screenshots; never saved
    func setDemo(_ records: [ScanRecord]) {
        demo = true
        self.records = records
    }

    @ObservationIgnored private var demo = false

    private func save() {
        guard !demo else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(records).write(to: file, options: .atomic)
    }
}

// MARK: - Quarantine

@MainActor
@Observable
final class QuarantineModel {
    private(set) var items: [QuarantineItem] = []
    private(set) var allowed: [AllowedFile] = []
    var error: String?
    @ObservationIgnored let store: QuarantineStore
    @ObservationIgnored private let allowStore: AllowListStore

    init(store: QuarantineStore, allowStore: AllowListStore) {
        self.store = store
        self.allowStore = allowStore
        refresh()
        allowed = allowStore.load()
    }

    var allowedHashes: Set<String> { Set(allowed.map(\.sha256)) }

    /// Sample data for screenshots
    func setDemo(items: [QuarantineItem], allowed: [AllowedFile]) {
        self.items = items
        self.allowed = allowed
        demo = true
    }

    @ObservationIgnored private var demo = false
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    func refresh() {
        guard !demo else { return }
        items = store.list()
    }

    func quarantine(path: String, signature: String) throws -> QuarantineItem {
        let item = try store.add(path: path, signature: signature)
        refresh()
        return item
    }

    /// Puts it back. With `trust`, Dr. Mac won't flag this file again.
    func restore(_ item: QuarantineItem, trust: Bool) -> String? {
        do {
            let path = try store.restore(item)
            if trust { allow(sha256: item.sha256, name: item.name, signature: item.signature) }
            error = nil
            refresh()
            return path
        } catch {
            self.error = error.localizedDescription
            refresh()
            return nil
        }
    }

    /// Whether it's gone
    @discardableResult
    func delete(_ item: QuarantineItem) -> Bool {
        defer { refresh() }
        do {
            try store.delete(item)
            error = nil
            return true
        } catch {
            self.error = "Couldn't delete \(item.name): \(error.localizedDescription)"
            return false
        }
    }

    /// Returns the ones actually deleted
    @discardableResult
    func deleteAll() -> [QuarantineItem] {
        var gone: [QuarantineItem] = []
        var failed = 0
        for item in items {
            if (try? store.delete(item)) != nil { gone.append(item) } else { failed += 1 }
        }
        error = failed > 0 ? "Couldn't delete \(failed) file\(failed == 1 ? "" : "s"). Try again, or remove \(failed == 1 ? "it" : "them") from Finder." : nil
        refresh()
        return gone
    }

    func allow(sha256: String, name: String, signature: String) {
        guard !sha256.isEmpty, !allowed.contains(where: { $0.sha256 == sha256 }) else { return }
        allowed.insert(AllowedFile(sha256: sha256, name: name, signature: signature, date: Date()), at: 0)
        allowStore.save(allowed)
    }

    /// Several at once, saved once
    func allow(_ files: [AllowedFile]) {
        var known = Set(allowed.map(\.sha256))
        for file in files where !file.sha256.isEmpty && !known.contains(file.sha256) {
            allowed.insert(file, at: 0)
            known.insert(file.sha256)
        }
        allowStore.save(allowed)
    }

    func removeAllAllowed() {
        allowed.removeAll()
        allowStore.save(allowed)
    }

    func removeAllowed(_ file: AllowedFile) {
        allowed.removeAll { $0.sha256 == file.sha256 }
        allowStore.save(allowed)
    }
}

// MARK: - Definitions

@MainActor
@Observable
final class DefinitionsModel {
    private(set) var info: DefinitionsInfo
    private(set) var isUpdating = false
    /// Download progress of the database being fetched, when known
    private(set) var progress: Double?
    private(set) var fetching: String?
    private(set) var lastOutcome: DefinitionsUpdater.Outcome?
    private(set) var engineOutdated = false
    private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: "definitionsLastCheck") as? Date
    /// The last check that reached ClamAV's servers (updated, or already current)
    private(set) var lastSuccess: Date? = UserDefaults.standard.object(forKey: "definitionsLastSuccess") as? Date

    @ObservationIgnored private let paths: ClamPaths
    @ObservationIgnored private let daemon: ScanDaemon
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored var autoUpdate: () -> Bool = { true }
    /// The first definitions have arrived: things waiting on them can start
    @ObservationIgnored var onReady: (() -> Void)?
    @ObservationIgnored private var announcedReady = false

    private func announceIfReady() {
        guard isReady, !announcedReady else { return }
        announcedReady = true
        onReady?()
    }
    /// How often to ask ClamAV's servers for new definitions. ClamAV publishes
    /// several times a day and asks clients not to check more than once an hour.
    static let interval: TimeInterval = 4 * 3600

    init(paths: ClamPaths, daemon: ScanDaemon) {
        self.paths = paths
        self.daemon = daemon
        info = DefinitionsInfo.read(from: paths.definitions)
        // Ready at launch: startServices applies the settings itself
        announcedReady = info.isComplete
    }

    var isReady: Bool { info.isComplete }

    /// Updates haven't got through for three days. (ClamAV doesn't publish
    /// every day, so the age of the files themselves says little.)
    var isOutdated: Bool {
        guard isReady else { return false }
        guard let lastSuccess else {
            // Never confirmed: only worry once the files are clearly old
            return info.newest.map { Date().timeIntervalSince($0) > 7 * 86400 } ?? false
        }
        return Date().timeIntervalSince(lastSuccess) > 3 * 86400
    }

    /// Checks at launch (if due), then every half hour whether a check is due
    func startAutomaticUpdates() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateIfDue() }
        }
        updateIfDue()
    }

    func updateIfDue() {
        // Without definitions nothing works, so always fetch those
        let due = !isReady || lastCheck.map { Date().timeIntervalSince($0) > Self.interval } ?? true
        guard due, isReady ? autoUpdate() : true else { return }
        update()
    }

    func update() {
        guard !isUpdating else { return }
        isUpdating = true
        progress = nil
        fetching = nil
        let updater = DefinitionsUpdater(paths: paths)
        let report: @Sendable (String?, Double?) -> Void = { [weak self] name, fraction in
            Task { @MainActor in
                self?.fetching = name
                self?.progress = fraction
            }
        }
        Task { [weak self] in
            let report = await updater.run(progress: report)
            guard let self else { return }
            lastOutcome = report.outcome
            engineOutdated = report.engineOutdated
            lastCheck = Date()
            UserDefaults.standard.set(lastCheck, forKey: "definitionsLastCheck")
            if report.outcome == .updated || report.outcome == .upToDate {
                lastSuccess = lastCheck
                UserDefaults.standard.set(lastSuccess, forKey: "definitionsLastSuccess")
            }
            info = DefinitionsInfo.read(from: paths.definitions)
            isUpdating = false
            announceIfReady()
            progress = nil
            fetching = nil
            if report.outcome == .updated { await daemon.reload() }
        }
    }

    func refresh() {
        guard !demo else { return }
        info = DefinitionsInfo.read(from: paths.definitions)
        announceIfReady()
    }

    /// Sample data for screenshots
    func setDemo(_ info: DefinitionsInfo, lastCheck: Date) {
        self.info = info
        self.lastCheck = lastCheck
        lastSuccess = lastCheck
        demo = true
    }

    @ObservationIgnored private var demo = false
}

// MARK: - Watching folders

/// Scans new files in the watched folders as they arrive
@MainActor
@Observable
final class ProtectionModel {
    private(set) var isWatching = false
    private(set) var checkedToday = 0
    private(set) var lastChecked: (name: String, date: Date)?
    /// Files waiting while the scanner loads
    private(set) var queued = 0

    @ObservationIgnored private let daemon: ScanDaemon
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var watchedNow: [String] = []
    @ObservationIgnored private var day = Calendar.current.startOfDay(for: Date())
    @ObservationIgnored var handleThreats: ([Detection]) async -> [Detection] = { $0 }
    @ObservationIgnored var onDetections: (([Detection]) -> Void)?
    @ObservationIgnored var ignore: () -> [String] = { [] }

    init(daemon: ScanDaemon) {
        self.daemon = daemon
    }

    func apply(enabled: Bool, folders: [String], definitionsReady: Bool) {
        let folders = enabled && definitionsReady ? folders : []
        guard folders != watchedNow || (watcher == nil) != folders.isEmpty else { return }
        watcher?.stop()
        watcher = nil
        watchedNow = folders
        isWatching = !folders.isEmpty
        guard !folders.isEmpty else { return }
        let watcher = FolderWatcher(ignore: ignore()) { [weak self] paths in
            Task { @MainActor in self?.check(paths) }
        }
        watcher.start(folders)
        self.watcher = watcher
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        watchedNow = []
        isWatching = false
    }

    /// Sample data for screenshots
    func setDemo(watching: Bool, checked: Int, last: (String, Date)?) {
        isWatching = watching
        checkedToday = checked
        lastChecked = last.map { (name: $0.0, date: $0.1) }
    }

    /// Scans new files. Nothing is dropped: if the scanner can't start, the
    /// files wait and are tried again; a file that couldn't be read (still
    /// locked by whatever wrote it) gets another go a little later.
    private func check(_ paths: [String], attempt: Int = 0) {
        queued += paths.count
        Task {
            defer { queued = max(0, queued - paths.count) }
            guard let client = try? await daemon.acquire() else {
                // Try again every minute for an hour (definitions updating,
                // low memory…), then leave them to the next scan
                if attempt < 60, isWatching { retry(paths, after: 60, attempt: attempt + 1) }
                return
            }
            let results = await Task.detached(priority: .utility) {
                paths.map { ($0, client.scan($0)) }
            }.value
            await daemon.release()
            var found: [Detection] = []
            var again: [String] = []
            for (path, verdict) in results {
                switch verdict {
                case .infected(let signature): found.append(Detection(path: path, signature: signature))
                case .error(let message) where !Verdict.isPrivacyBlock(message): again.append(path)
                default: break
                }
            }
            if !again.isEmpty, attempt < 2 { retry(again, after: 15, attempt: attempt + 1) }
            let today = Calendar.current.startOfDay(for: Date())
            if today != day { day = today; checkedToday = 0 }
            checkedToday += paths.count - again.count
            if let last = paths.last { lastChecked = ((last as NSString).lastPathComponent, Date()) }
            guard !found.isEmpty else { return }
            let handled = await handleThreats(found)
            if !handled.isEmpty { onDetections?(handled) }
        }
    }

    private func retry(_ paths: [String], after seconds: Double, attempt: Int) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, isWatching else { return }
            let still = paths.filter { FileManager.default.fileExists(atPath: $0) }
            if !still.isEmpty { check(still, attempt: attempt) }
        }
    }
}

// MARK: - Scheduled scans

@MainActor
final class Scheduler {
    private var timer: Timer?
    private let settings: AppSettings
    private let run: (ScanKind) -> Bool

    /// `run` starts a scan and says whether it could (not if one is running)
    init(settings: AppSettings, run: @escaping (ScanKind) -> Bool) {
        self.settings = settings
        self.run = run
    }

    private var lastRun: Date? {
        get { UserDefaults.standard.object(forKey: "scheduleLastRun") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "scheduleLastRun") }
    }

    func start() {
        // A schedule that's just been set up shouldn't fire for a past slot
        if lastRun == nil { lastRun = Date() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// When the most recent slot was, at or before now
    nonisolated static func lastSlot(_ schedule: ScanSchedule, hour: Int, lastRun: Date, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch schedule {
        case .off:
            return nil
        case .daily:
            guard let today = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) else { return nil }
            return today <= now ? today : calendar.date(byAdding: .day, value: -1, to: today)
        case .weekly:
            // A week after the last run, at the chosen hour
            guard let week = calendar.date(byAdding: .day, value: 7, to: lastRun),
                  let slot = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: week) else { return nil }
            return slot <= now ? slot : nil
        }
    }

    /// Turning a schedule on or moving it starts counting from now, so a slot
    /// that passed before the change doesn't fire straight away
    private func noteChanges() {
        let config = "\(settings.schedule.rawValue)@\(settings.scheduleHour)"
        guard UserDefaults.standard.string(forKey: "scheduleConfig") != config else { return }
        UserDefaults.standard.set(config, forKey: "scheduleConfig")
        lastRun = Date()
    }

    func tick() {
        noteChanges()
        let last = lastRun ?? Date()
        guard let slot = Self.lastSlot(settings.schedule, hour: settings.scheduleHour, lastRun: last), slot > last else { return }
        if run(settings.scheduledKind) { lastRun = Date() }
    }

    /// When the next scheduled scan will run, for the settings screen
    func nextRun() -> Date? {
        noteChanges()
        let calendar = Calendar.current
        let last = lastRun ?? Date()
        switch settings.schedule {
        case .off: return nil
        case .daily:
            guard let today = calendar.date(bySettingHour: settings.scheduleHour, minute: 0, second: 0, of: Date()) else { return nil }
            return today > Date() && today > last ? today : calendar.date(byAdding: .day, value: 1, to: today)
        case .weekly:
            guard let week = calendar.date(byAdding: .day, value: 7, to: last) else { return nil }
            return calendar.date(bySettingHour: settings.scheduleHour, minute: 0, second: 0, of: week)
        }
    }
}

// MARK: - Notifications

enum Notifier {
    static let driveCategory = "drive"
    static let scanAction = "scan"
    static let ignoreAction = "ignore"

    static func requestPermission() {
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([
            UNNotificationCategory(identifier: driveCategory, actions: [
                UNNotificationAction(identifier: scanAction, title: "Scan", options: []),
                UNNotificationAction(identifier: ignoreAction, title: "Don't ask for this drive", options: []),
            ], intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// "t7ssd connected: check it?" with Scan and Don't ask buttons
    static func driveConnected(_ drive: ExternalDrive) {
        let content = UNMutableNotificationContent()
        content.title = "Check \(drive.name) for threats?"
        content.body = "Dr. Mac can scan the drive you just connected."
        content.categoryIdentifier = driveCategory
        content.userInfo = ["drive": drive.id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "drive-\(drive.id)", content: content, trigger: nil))
    }

    static func threats(_ detections: [Detection], source: String) {
        guard !detections.isEmpty else { return }
        let content = UNMutableNotificationContent()
        let moved = detections.allSatisfy { if case .quarantined = $0.action { true } else { false } }
        if detections.count == 1, let one = detections.first {
            content.title = "Dr. Mac found a threat"
            content.body = "\(one.name): \(Friendly.threat(one.signature)). "
                + (moved ? "It's been moved to quarantine." : "Open Dr. Mac to deal with it.")
        } else {
            content.title = "Dr. Mac found \(detections.count) threats"
            content.body = "In \(source). " + (moved ? "They've been moved to quarantine." : "Open Dr. Mac to deal with them.")
        }
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    static func scanFinished(_ record: ScanRecord) {
        let content = UNMutableNotificationContent()
        content.title = "\(record.title) finished"
        content.body = record.scannerFailed == true
            ? "The scanner stopped working partway, so not everything was checked. Try again from Dr. Mac."
            : record.threats.isEmpty
            ? "\(Friendly.files(record.files)) checked. Nothing found."
            : "\(record.threats.count) threat\(record.threats.count == 1 ? "" : "s") found."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

/// Wording for people who don't speak antivirus
enum Friendly {
    /// "1 file", "8,412 files"
    static func files(_ n: Int) -> String { "\(n.formatted()) file\(n == 1 ? "" : "s")" }

    /// "Win.Trojan.Agent-123" → "a trojan". Falls back to "malware".
    static func threat(_ signature: String) -> String {
        let s = signature.lowercased()
        if s.contains("eicar") { return "the harmless EICAR test file" }
        if s.hasPrefix("pua.") { return "a potentially unwanted app" }
        if s.contains("phish") { return "a phishing page" }
        if s.contains("ransom") { return "ransomware" }
        if s.contains("trojan") { return "a trojan" }
        if s.contains("adware") { return "adware" }
        if s.contains("backdoor") { return "a backdoor" }
        if s.contains("miner") || s.contains("coinminer") { return "a cryptominer" }
        if s.contains("exploit") { return "an exploit" }
        if s.contains("worm") { return "a worm" }
        if s.contains("macro") || s.hasPrefix("doc.") || s.hasPrefix("xls.") { return "a booby-trapped document" }
        if s.hasPrefix("heuristics.") { return "something suspicious" }
        return "malware"
    }

    /// A short label for a tag: "Trojan", "Adware"
    static func kind(_ signature: String) -> String {
        let phrase = threat(signature)
        if phrase.hasPrefix("the harmless EICAR") { return "Test file" }
        if phrase == "a potentially unwanted app" { return "Unwanted app" }
        if phrase == "a booby-trapped document" { return "Bad document" }
        if phrase == "something suspicious" { return "Suspicious" }
        let noun = phrase.replacingOccurrences(of: #"^(a|an) "#, with: "", options: .regularExpression)
        return noun.prefix(1).uppercased() + noun.dropFirst()
    }

    /// Which platform the threat is for: most of ClamAV's catch is Windows malware,
    /// which can't run on a Mac but could be passed on
    static func platform(_ signature: String) -> String? {
        let prefix = signature.split(separator: ".").first.map(String.init)?.lowercased() ?? ""
        switch prefix {
        case "win": return "Windows"
        case "osx", "macos": return "Mac"
        case "unix", "linux", "elf": return "Linux"
        case "andr", "android": return "Android"
        case "doc", "xls", "pdf", "rtf": return "Documents"
        case "html", "js", "php", "email": return "Web and email"
        default: return nil
        }
    }

    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static func ago(_ date: Date?) -> String {
        guard let date else { return "Never" }
        if Date().timeIntervalSince(date) < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    /// "~/Downloads" for a path in the home folder
    static func shortPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
