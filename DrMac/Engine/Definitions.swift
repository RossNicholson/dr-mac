import Foundation

/// What's in the definitions folder, read from the headers of ClamAV's
/// database files (main, daily, bytecode)
struct DefinitionsInfo: Equatable, Sendable {
    struct Database: Equatable, Sendable {
        let name: String
        let version: Int
        let signatures: Int
        let built: Date
    }

    let databases: [Database]

    var isEmpty: Bool { databases.isEmpty }
    /// Main and daily are the two that matter; bytecode is a small extra
    var isComplete: Bool {
        Set(databases.map(\.name)).isSuperset(of: ["main", "daily"])
    }
    var signatures: Int { databases.reduce(0) { $0 + $1.signatures } }
    var daily: Database? { databases.first { $0.name == "daily" } }
    /// When the newest database was built by ClamAV
    var newest: Date? { databases.map(\.built).max() }

    /// Reads every .cvd/.cld header in the folder
    static func read(from folder: URL) -> DefinitionsInfo {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: nil)) ?? []
        var byName: [String: Database] = [:]
        for file in files where ["cvd", "cld"].contains(file.pathExtension) {
            guard let header = Self.header(of: file), let db = parse(header: header, name: file.deletingPathExtension().lastPathComponent) else { continue }
            // A .cld (updated in place) beats an older .cvd of the same database
            if let existing = byName[db.name], existing.version >= db.version { continue }
            byName[db.name] = db
        }
        let order = ["main", "daily", "bytecode"]
        return DefinitionsInfo(databases: byName.values.sorted {
            (order.firstIndex(of: $0.name) ?? 9, $0.name) < (order.firstIndex(of: $1.name) ?? 9, $1.name)
        })
    }

    private static func header(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// "ClamAV-VDB:25 Nov 2026 06-26 +0000:28194:355842:90:md5:dsig:builder:1764051959"
    static func parse(header: String, name: String) -> Database? {
        let fields = header.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            .components(separatedBy: ":")
        guard fields.count >= 9, fields[0] == "ClamAV-VDB",
              let version = Int(fields[2]), let sigs = Int(fields[3]) else { return nil }
        let stamp = fields[8].trimmingCharacters(in: .whitespaces.union(.controlCharacters)).prefix { $0.isNumber }
        let built: Date
        if let seconds = TimeInterval(stamp), seconds > 0 {
            built = Date(timeIntervalSince1970: seconds)
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "d MMM yyyy HH-mm Z"
            built = formatter.date(from: fields[1]) ?? .distantPast
        }
        return Database(name: name, version: version, signatures: sigs, built: built)
    }
}

/// Runs ClamAV's own updater (freshclam), which downloads definitions straight
/// from ClamAV's servers (database.clamav.net)
struct DefinitionsUpdater: Sendable {
    let paths: ClamPaths

    enum Outcome: Equatable, Sendable {
        case updated
        case upToDate
        /// ClamAV's servers asked us to wait (too many updates in a short time)
        case coolDown(String)
        case failed(String)
    }

    struct Report: Equatable, Sendable {
        var outcome: Outcome
        /// freshclam says the bundled ClamAV is older than the newest release
        var engineOutdated = false
    }

    /// `progress` gets (database being fetched, fraction 0...1) while downloading
    func run(progress: @escaping @Sendable (String?, Double?) -> Void) async -> Report {
        do {
            try paths.makeFolders()
            try freshclamConfig(paths: paths).write(to: paths.freshclamConf, atomically: true, encoding: .utf8)
        } catch {
            return Report(outcome: .failed("Couldn't set up Dr. Mac's folder: \(error.localizedDescription)"))
        }

        let process = Process()
        process.executableURL = paths.freshclam
        process.arguments = ["--config-file=\(paths.freshclamConf.path)", "--stdout", "--show-progress"]
        process.environment = paths.environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let collector = OutputCollector(progress: progress)
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { collector.add(data) }
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Report, Never>) in
                process.terminationHandler = { finished in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    if let rest = try? pipe.fileHandleForReading.readToEnd() { collector.add(rest) }
                    continuation.resume(returning: Self.report(status: finished.terminationStatus, output: collector.text))
                }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(returning: Report(outcome: .failed("Couldn't start the updater: \(error.localizedDescription)")))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// freshclam's exit status: 0 updated, 1 already up to date, anything else
    /// went wrong (the text says what)
    static func report(status: Int32, output: String) -> Report {
        let lines = output.components(separatedBy: .newlines)
        let outdated = output.contains("OUTDATED")
        if let cool = lines.first(where: { $0.localizedCaseInsensitiveContains("cool-down") }) {
            let note = cool.replacingOccurrences(of: #"^(ERROR|WARNING):\s*"#, with: "", options: .regularExpression)
            return Report(outcome: .coolDown(note.trimmingCharacters(in: .whitespaces)), engineOutdated: outdated)
        }
        switch status {
        case 0:
            // 0 also means "nothing new" on some paths; tell the two apart by the text
            let updated = lines.contains { $0.contains(" updated (version:") }
            return Report(outcome: updated ? .updated : .upToDate, engineOutdated: outdated)
        case 1:
            return Report(outcome: .upToDate, engineOutdated: outdated)
        default:
            let errors = lines.filter { $0.hasPrefix("ERROR:") }
                .map { $0.replacingOccurrences(of: "ERROR: ", with: "") }
            let message = errors.first(where: { !$0.contains("Update failed") }) ?? errors.first
                ?? "The updater stopped with code \(status)."
            return Report(outcome: .failed(Self.friendly(message)), engineOutdated: outdated)
        }
    }

    static func friendly(_ message: String) -> String {
        if message.localizedCaseInsensitiveContains("Can't connect") || message.localizedCaseInsensitiveContains("resolve")
            || message.localizedCaseInsensitiveContains("connection") {
            return "Couldn't reach ClamAV's servers. Check your internet connection."
        }
        return message
    }
}

/// Gathers freshclam's output and turns its progress bars into numbers
private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""
    private var current: String?
    private let progress: @Sendable (String?, Double?) -> Void

    init(progress: @escaping @Sendable (String?, Double?) -> Void) {
        self.progress = progress
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return buffer
    }

    func add(_ data: Data) {
        let chunk = String(decoding: data, as: UTF8.self)
        lock.lock()
        buffer += chunk
        if buffer.count > 400_000 { buffer = String(buffer.suffix(200_000)) }
        // "daily database available for download (remote version: 28194)"
        for line in chunk.components(separatedBy: .newlines) {
            if let range = line.range(of: " database available for download") {
                current = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        let name = current
        lock.unlock()

        // "[=====>   ]   12.40MiB/89.07MiB": the last one in the chunk is the newest
        let pattern = #"([\d.]+)([KMG]i?B)/([\d.]+)([KMG]i?B)"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.matches(in: chunk, range: NSRange(chunk.startIndex..., in: chunk)).last,
           let done = Self.bytes(chunk, match, 1, 2), let total = Self.bytes(chunk, match, 3, 4), total > 0 {
            progress(name, min(1, done / total))
        } else if chunk.contains("Testing database") {
            progress(name, nil)
        }
    }

    private static func bytes(_ text: String, _ match: NSTextCheckingResult, _ number: Int, _ unit: Int) -> Double? {
        guard let n = Range(match.range(at: number), in: text), let u = Range(match.range(at: unit), in: text),
              let value = Double(text[n]) else { return nil }
        switch text[u].first {
        case "K": return value * 1024
        case "M": return value * 1024 * 1024
        case "G": return value * 1024 * 1024 * 1024
        default: return value
        }
    }
}
