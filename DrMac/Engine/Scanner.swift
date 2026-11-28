import Darwin
import Foundation

/// What the scanner said about one file
enum Verdict: Equatable, Sendable {
    case clean
    case infected(signature: String)
    /// Couldn't be scanned (no permission, vanished, too big…)
    case error(String)

    /// Parses one clamd reply: "/path: OK", "/path: Eicar-Test-Signature FOUND",
    /// "/path: Access denied. ERROR". Paths can contain ": ", signature names can't.
    static func parse(_ reply: String) -> Verdict {
        var text = reply.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
        // A reply in a session starts with its request number: "12: /path: OK"
        if let match = text.range(of: #"^\d+: "#, options: .regularExpression) { text.removeSubrange(match) }
        if text.hasSuffix(" FOUND"), let colon = text.range(of: ": ", options: .backwards) {
            let signature = text[colon.upperBound...].dropLast(" FOUND".count)
            return .infected(signature: String(signature).trimmingCharacters(in: .whitespaces))
        }
        if text.hasSuffix(": OK") || text == "OK" { return .clean }
        if text.hasSuffix(" ERROR"), let colon = text.range(of: ": ", options: .backwards) {
            return .error(String(text[colon.upperBound...].dropLast(" ERROR".count)).trimmingCharacters(in: .whitespaces))
        }
        return .error(text.isEmpty ? "No answer from the scanner" : text)
    }
}

enum ScannerError: LocalizedError, Equatable {
    case noDefinitions
    case couldNotStart(String)
    case notResponding

    var errorDescription: String? {
        switch self {
        case .noDefinitions: "Dr. Mac doesn't have its virus definitions yet."
        case .couldNotStart(let why): "The scanner couldn't start. \(why)"
        case .notResponding: "The scanner stopped answering."
        }
    }
}

/// Talks to clamd over its local socket. Each request uses its own connection,
/// so many files can be scanned at once without their replies mixing.
struct ClamdClient: Sendable {
    let socketPath: String

    /// Sends one command ("zSCAN /path", "zPING"…) and returns the reply
    func send(_ command: String, timeout: TimeInterval = 300) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ScannerError.notResponding }
        defer { close(fd) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ScannerError.notResponding }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { throw ScannerError.notResponding }

        let bytes = Array(command.utf8) + [0]
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard n > 0 else { throw ScannerError.notResponding }
            sent += n
        }

        var reply = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            reply.append(contentsOf: chunk[0..<n])
            if reply.last == 0 { break }
        }
        guard !reply.isEmpty else { throw ScannerError.notResponding }
        return String(decoding: reply, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0\n"))
    }

    func ping() -> Bool { (try? send("zPING", timeout: 5)) == "PONG" }

    func scan(_ path: String) -> Verdict {
        do {
            return Verdict.parse(try send("zSCAN \(path)"))
        } catch {
            return .error((error as? LocalizedError)?.errorDescription ?? "No answer from the scanner")
        }
    }
}

/// Owns the clamd process. It's started when something needs scanning (it
/// takes a few seconds to load the definitions and holds them in memory, about
/// 1.5 GB) and stopped again after a while with nothing to do, unless the
/// user asked to keep it ready.
actor ScanDaemon {
    let paths: ClamPaths
    private var process: Process?
    private var options = ScannerOptions()
    private var runningOptions: ScannerOptions?
    private var users = 0
    private var lastUsed = Date()
    private var idleTask: Task<Void, Never>?
    private var starting: Task<Void, Error>?
    /// Minutes with nothing to scan before the scanner is unloaded; nil keeps it loaded
    private var idleMinutes: Double? = 5

    /// Tells the app whether the scanner is loaded, for the status line
    private var onStateChange: (@Sendable (Bool) -> Void)?

    init(paths: ClamPaths) {
        self.paths = paths
    }

    var client: ClamdClient { ClamdClient(socketPath: paths.socket.path) }
    var isRunning: Bool { process?.isRunning == true }

    func setStateHandler(_ handler: @escaping @Sendable (Bool) -> Void) {
        onStateChange = handler
    }

    /// New settings apply the next time the scanner starts; if it's loaded and
    /// idle, it restarts straight away
    func configure(_ options: ScannerOptions, keepLoaded: Bool) async {
        self.options = options
        idleMinutes = keepLoaded ? nil : 5
        if let running = runningOptions, running != options, users == 0 {
            stop()
            if keepLoaded { try? await start() }
        } else if keepLoaded, !isRunning, DefinitionsInfo.read(from: paths.definitions).isComplete {
            try? await start()
        }
        scheduleIdleStop()
    }

    /// Call before scanning; pair with `release()`. Starts the scanner if needed.
    func acquire() async throws -> ClamdClient {
        users += 1
        idleTask?.cancel()
        do {
            try await start()
        } catch {
            users -= 1
            scheduleIdleStop()
            throw error
        }
        return client
    }

    func release() {
        users = max(0, users - 1)
        lastUsed = Date()
        scheduleIdleStop()
    }

    /// Starts clamd (if it isn't running) and waits until it answers
    func start() async throws {
        if isRunning, client.ping() { return }
        if let starting { return try await starting.value }
        let task = Task { try await launch() }
        starting = task
        defer { starting = nil }
        try await task.value
    }

    private func launch() async throws {
        guard DefinitionsInfo.read(from: paths.definitions).isComplete else { throw ScannerError.noDefinitions }
        stop()
        Self.killStale(pidFile: paths.clamdPid)
        try paths.makeFolders()
        let config = options.clamdConfig(paths: paths)
        try config.write(to: paths.clamdConf, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: paths.socket)

        let process = Process()
        process.executableURL = paths.clamd
        process.arguments = ["--config-file=\(paths.clamdConf.path)"]
        process.environment = paths.environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let log = LogTail()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { log.add(data) }
        }
        process.terminationHandler = { [weak self] _ in
            Task { await self?.processEnded() }
        }
        do {
            try process.run()
        } catch {
            throw ScannerError.couldNotStart(error.localizedDescription)
        }
        self.process = process
        runningOptions = options
        Self.watch(clamd: process.processIdentifier)

        // Loading takes a few seconds (longer on older Macs)
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            if !process.isRunning {
                self.process = nil
                runningOptions = nil
                throw ScannerError.couldNotStart(log.lastError ?? "It stopped while loading.")
            }
            if FileManager.default.fileExists(atPath: paths.socket.path), client.ping() {
                onStateChange?(true)
                return
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        stop()
        throw ScannerError.couldNotStart("It took too long to load the definitions.")
    }

    private func processEnded() {
        if process?.isRunning == false {
            process = nil
            runningOptions = nil
            onStateChange?(false)
        }
    }

    /// Asks clamd to re-read the definitions after an update
    func reload() {
        guard isRunning else { return }
        _ = try? client.send("zRELOAD", timeout: 10)
    }

    func stop() {
        idleTask?.cancel()
        guard let process else { return }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        self.process = nil
        runningOptions = nil
        try? FileManager.default.removeItem(at: paths.socket)
        onStateChange?(false)
    }

    private func scheduleIdleStop() {
        idleTask?.cancel()
        guard let minutes = idleMinutes, users == 0, isRunning else { return }
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled else { return }
            await self?.stopIfIdle()
        }
    }

    private func stopIfIdle() {
        if users == 0 { stop() }
    }

    /// macOS doesn't stop child processes when their parent dies, so if Dr. Mac
    /// crashes or is force-quit, clamd would keep its 1.5 GB until logout. A
    /// tiny shell loop checks every few seconds and stops clamd once Dr. Mac
    /// has gone; it ends by itself when clamd stops normally.
    private static func watch(clamd: pid_t) {
        let app = ProcessInfo.processInfo.processIdentifier
        let script = """
        while kill -0 \(app) 2>/dev/null; do
          kill -0 \(clamd) 2>/dev/null || exit 0
          sleep 5
        done
        case "$(ps -p \(clamd) -o comm= 2>/dev/null)" in *clamd) kill \(clamd) ;; esac
        """
        let watchdog = Process()
        watchdog.executableURL = URL(fileURLWithPath: "/bin/sh")
        watchdog.arguments = ["-c", script]
        watchdog.standardOutput = FileHandle.nullDevice
        watchdog.standardError = FileHandle.nullDevice
        try? watchdog.run()
    }

    /// A clamd left over from a crash would hold the socket and the memory
    static func killStale(pidFile: URL) {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if path.hasSuffix("/clamav/bin/clamd") { kill(pid, SIGTERM) }
        }
        try? FileManager.default.removeItem(at: pidFile)
    }
}

/// Keeps the end of clamd's output, to explain a failed start
private final class LogTail: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    func add(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        text += String(decoding: data, as: UTF8.self)
        if text.count > 20_000 { text = String(text.suffix(10_000)) }
    }

    var lastError: String? {
        lock.lock(); defer { lock.unlock() }
        let lines = text.components(separatedBy: .newlines).filter { $0.hasPrefix("ERROR:") }
        return lines.last.map { $0.replacingOccurrences(of: "ERROR: ", with: "") }
    }
}
