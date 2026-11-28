import Foundation
import Observation

enum ScanKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case quick, full, custom, watch

    var id: String { rawValue }
    var title: String {
        switch self {
        case .quick: "Quick scan"
        case .full: "Full scan"
        case .custom: "Scan"
        case .watch: "New file check"
        }
    }

    /// The places a quick scan looks: where downloads and attachments land and
    /// where malware sets itself up to run at login
    static func quickRoots(home: String = NSHomeDirectory()) -> [String] {
        [
            home + "/Downloads", home + "/Desktop",
            home + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons",
            "/Library/StartupItems", home + "/Library/Application Scripts",
            home + "/Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
            home + "/Library/Mobile Documents/com~apple~CloudDocs/Downloads",
            "/Users/Shared", "/private/tmp",
        ]
    }

    /// A full scan: everything you and your apps can change (not the sealed system volume)
    static func fullRoots(home: String = NSHomeDirectory()) -> [String] {
        [home, "/Users/Shared", "/Applications", "/Library", "/opt", "/usr/local", "/private/tmp"]
    }
}

/// One threat found by a scan, and what happened to it
struct Detection: Codable, Identifiable, Equatable, Sendable {
    enum Action: Codable, Equatable, Sendable {
        /// Waiting for the user
        case found
        case quarantined(UUID)
        case couldNotMove(String)
        case allowed
        case restored
        case deleted
        /// It wasn't there any more when the user looked
        case gone
    }

    var id = UUID()
    let path: String
    let signature: String
    var action: Action = .found

    var name: String { (path as NSString).lastPathComponent }
    /// ClamAV's "potentially unwanted" checks (PUA.*). They often flag
    /// developer tools, game files and browser caches by mistake, so they're
    /// never quarantined without asking.
    var isUnwanted: Bool { signature.lowercased().hasPrefix("pua.") }
    var needsAttention: Bool {
        switch action {
        case .found, .couldNotMove: true
        default: false
        }
    }
}

/// A finished scan, as kept in History
struct ScanRecord: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    let kind: ScanKind
    var scheduled = false
    /// What was scanned, for custom scans ("Invoice.pdf", "3 items")
    var label: String?
    let started: Date
    var finished: Date
    var files: Int
    var bytes: Int64
    var threats: [Detection]
    /// Files that couldn't be scanned for some other reason (vanished, too slow…)
    var errors: Int
    /// Folders macOS didn't let it into (usually: Full Disk Access is off)
    var denied: Int
    var cancelled: Bool
    /// Files macOS kept private (optional: older records don't have it)
    var privateFiles: Int?
    /// The scanner stopped working partway, so the rest wasn't checked
    var scannerFailed: Bool?
    /// Files over the size limits, not (fully) checked
    var tooBig: Int?

    /// Files the scanner actually looked through
    var checked: Int { max(0, files - errors - (privateFiles ?? 0) - (tooBig ?? 0)) }

    /// Some files or folders weren't checked
    var incomplete: Bool {
        errors > 0 || denied > 0 || (privateFiles ?? 0) > 0 || (tooBig ?? 0) > 0 || scannerFailed == true
    }

    var title: String {
        if kind == .custom, let label { return "Scan of \(label)" }
        return (scheduled ? "Scheduled " : "") + (scheduled ? kind.title.lowercased() : kind.title)
    }
}

/// Live numbers while a scan runs, shared between the scanning threads and
/// the screen (which reads them a few times a second)
final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _files = 0
    private var _bytes: Int64 = 0
    private var _current = ""
    private var _threats: [Detection] = []
    private var _errors = 0
    private var _private = 0
    private var _tooBig = 0
    private var _total: Int?
    private var _cancelled = false
    private var _scannerFailed = false

    struct Snapshot: Equatable, Sendable {
        var files = 0
        var bytes: Int64 = 0
        var current = ""
        var threats: [Detection] = []
        var errors = 0
        var privateFiles = 0
        var tooBig = 0
        var total: Int?
    }

    var snapshot: Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(files: _files, bytes: _bytes, current: _current, threats: _threats, errors: _errors,
                        privateFiles: _private, tooBig: _tooBig, total: _total)
    }

    var didScannerFail: Bool {
        lock.lock(); defer { lock.unlock() }
        return _scannerFailed
    }

    /// clamd died: stop, rather than "checking" every remaining file in vain
    func scannerFailed() { lock.lock(); _scannerFailed = true; _cancelled = true; lock.unlock() }

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }

    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    func setTotal(_ n: Int) { lock.lock(); _total = n; lock.unlock() }
    func starting(_ path: String) { lock.lock(); _current = path; lock.unlock() }

    func finished(_ path: String, size: Int64, verdict: Verdict) {
        lock.lock(); defer { lock.unlock() }
        _files += 1
        _bytes += size
        switch verdict {
        case .clean: break
        case .infected(let signature): _threats.append(Detection(path: path, signature: signature))
        case .error(let message):
            if Verdict.isPrivacyBlock(message) { _private += 1 } else { _errors += 1 }
        case .tooBig: _tooBig += 1
        }
    }
}

/// Runs scans with the bundled ClamAV and keeps the result on screen
@MainActor
@Observable
final class ScanModel {
    enum Phase: Equatable {
        case idle
        /// Loading the scanner and definitions
        case starting(ScanKind)
        case scanning(ScanKind)
        case finished(ScanRecord)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var progress = ScanCounter.Snapshot()
    private(set) var started: Date?

    @ObservationIgnored private let daemon: ScanDaemon
    @ObservationIgnored private var counter: ScanCounter?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var label: String?
    @ObservationIgnored private var scheduled = false
    /// Set by AppState: settings, allow list, quarantine and history
    @ObservationIgnored var context: (() -> ScanContext)?
    @ObservationIgnored var onFinished: ((ScanRecord) -> Void)?

    init(daemon: ScanDaemon) {
        self.daemon = daemon
    }

    var isRunning: Bool {
        switch phase {
        case .starting, .scanning: true
        default: false
        }
    }

    var runningKind: ScanKind? {
        switch phase {
        case .starting(let kind), .scanning(let kind): kind
        default: nil
        }
    }

    /// 0...1 once the files have been counted
    var fraction: Double? {
        guard let total = progress.total, total > 0 else { return nil }
        return min(1, Double(progress.files) / Double(total))
    }

    func start(_ kind: ScanKind, paths: [String] = [], scheduled: Bool = false) {
        guard !isRunning else { return }
        let context = context?() ?? ScanContext()
        let roots: [String] = switch kind {
        case .quick: ScanKind.quickRoots()
        case .full: ScanKind.fullRoots() + context.extraFullRoots
        case .custom, .watch: paths.map(FileWalker.normalise)
        }
        guard !roots.isEmpty else { return }
        label = kind == .custom ? Self.label(for: roots) : nil
        self.scheduled = scheduled
        let counter = ScanCounter()
        self.counter = counter
        progress = .init()
        started = Date()
        phase = .starting(kind)

        task = Task { [weak self, daemon] in
            let client: ClamdClient
            do {
                client = try await daemon.acquire()
            } catch {
                // Only if this is still the current scan (it may have been
                // cancelled while loading and another started since)
                if self?.counter === counter, !counter.isCancelled {
                    self?.phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                }
                return
            }
            guard let self, !counter.isCancelled else {
                await daemon.release()
                if self?.counter === counter { self?.phase = .idle }
                return
            }
            self.phase = .scanning(kind)
            let walker = FileWalker(skip: context.skip)
            let watch = Task { [weak self] in
                while !Task.isCancelled {
                    self?.progress = counter.snapshot
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            // Count in the background so the bar can show how far along it is
            Task.detached(priority: .utility) {
                var n = 0
                walker.walk(roots) { _, _ in
                    n += 1
                    return !counter.isCancelled
                }
                counter.setTotal(n)
            }
            let denied = await Task.detached(priority: .userInitiated) {
                Self.run(roots: roots, walker: walker, client: client, counter: counter)
            }.value
            await daemon.release()
            watch.cancel()
            progress = counter.snapshot
            await finish(kind: kind, counter: counter, denied: denied, context: context)
        }
    }

    /// Sample data for screenshots
    func setDemo(phase: Phase, progress: ScanCounter.Snapshot, started: Date?) {
        self.phase = phase
        self.progress = progress
        self.started = started
    }

    func cancel() {
        counter?.cancel()
        if case .starting = phase {
            task?.cancel()
            phase = .idle
        }
    }

    func dismiss() {
        guard !isRunning else { return }
        phase = .idle
    }

    /// Updates a threat on the results screen after the user acted on it
    func updateShown(_ detection: Detection) {
        updateShown([detection])
    }

    func updateShown(_ detections: [Detection]) {
        guard case .finished(var record) = phase else { return }
        let byID = Dictionary(detections.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var changed = false
        for i in record.threats.indices {
            if let new = byID[record.threats[i].id] { record.threats[i] = new; changed = true }
        }
        if changed { phase = .finished(record) }
    }

    /// Walks the roots and scans files several at a time (clamd scans each on
    /// its own thread). Returns how many folders couldn't be opened.
    nonisolated private static func run(roots: [String], walker: FileWalker, client: ClamdClient, counter: ScanCounter) -> Int {
        let lanes = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
        let slots = DispatchSemaphore(value: lanes)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.rossnicholson.DrMac.scan", qos: .userInitiated, attributes: .concurrent)
        let denied = walker.walk(roots) { path, size in
            guard !counter.isCancelled else { return false }
            slots.wait()
            group.enter()
            queue.async {
                defer { slots.signal(); group.leave() }
                guard !counter.isCancelled else { return }
                counter.starting(path)
                let verdict = client.scan(path)
                // No answer: a slow file times out, but if clamd itself has gone
                // every later file would fail too, so stop and say so. (A
                // clamd reloading definitions is busy, not gone.)
                if case .error(let message) = verdict, message == ScannerError.notResponding.errorDescription,
                   !client.isAlive() {
                    counter.scannerFailed()
                    return
                }
                counter.finished(path, size: size, verdict: verdict)
            }
            return true
        }
        group.wait()
        return denied
    }

    private func finish(kind: ScanKind, counter: ScanCounter, denied: Int, context: ScanContext) async {
        let snapshot = counter.snapshot
        let threats = await context.handleThreats(snapshot.threats)
        let record = ScanRecord(kind: kind, scheduled: scheduled, label: label, started: started ?? Date(), finished: Date(),
                                files: snapshot.files, bytes: snapshot.bytes, threats: threats,
                                errors: snapshot.errors, denied: denied, cancelled: counter.isCancelled,
                                privateFiles: snapshot.privateFiles,
                                scannerFailed: counter.didScannerFail ? true : nil,
                                tooBig: snapshot.tooBig > 0 ? snapshot.tooBig : nil)
        phase = .finished(record)
        counter.cancel()
        onFinished?(record)
    }

    static func label(for roots: [String]) -> String {
        if roots.count == 1 { return (roots[0] as NSString).lastPathComponent }
        return "\(roots.count) items"
    }
}

/// What a scan needs from the rest of the app
@MainActor
struct ScanContext {
    var skip: [String] = []
    /// Added to a full scan (connected drives, when that's turned on)
    var extraFullRoots: [String] = []
    /// Drops allowed files and quarantines the rest if the user wants that
    var handleThreats: ([Detection]) async -> [Detection] = { $0 }
}
