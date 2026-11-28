import CryptoKit
import Foundation

/// A file Dr. Mac moved out of harm's way
struct QuarantineItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let originalPath: String
    let signature: String
    let date: Date
    let size: Int64
    let sha256: String
    /// The file's permissions before it was locked away (older records: nil)
    var mode: Int?

    var name: String { (originalPath as NSString).lastPathComponent }
}

/// A file the user said is fine, by its contents (SHA-256), so a renamed or
/// re-downloaded copy isn't flagged either
struct AllowedFile: Codable, Identifiable, Equatable, Sendable {
    var id: String { sha256 }
    let sha256: String
    let name: String
    let signature: String
    let date: Date
}

enum QuarantineError: LocalizedError {
    case moveFailed(String)
    case restoreFailed(String)

    var errorDescription: String? {
        switch self {
        case .moveFailed(let why): "Couldn't move it into quarantine. \(why)"
        case .restoreFailed(let why): "Couldn't put it back. \(why)"
        }
    }
}

/// Quarantined files live in Application Support/Dr. Mac/Quarantine/<id>/,
/// read-only, with a note of where they came from. They can't run from there
/// and can be put back or deleted.
struct QuarantineStore: Sendable {
    let folder: URL

    private func itemFolder(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString) }
    private func payload(_ id: UUID) -> URL { itemFolder(id).appendingPathComponent("file") }
    private func record(_ id: UUID) -> URL { itemFolder(id).appendingPathComponent("record.json") }

    func list() -> [QuarantineItem] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return folders.compactMap { url in
            guard let data = try? Data(contentsOf: url.appendingPathComponent("record.json")) else { return nil }
            return try? decoder.decode(QuarantineItem.self, from: data)
        }
        .sorted { $0.date > $1.date }
    }

    /// Moves the file in. Same-disk moves are instant; from another disk it's
    /// copied then removed.
    func add(path: String, signature: String) throws -> QuarantineItem {
        let source = URL(fileURLWithPath: path)
        let fm = FileManager.default
        let attributes = try? fm.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let mode = (attributes?[.posixPermissions] as? NSNumber)?.intValue
        let hash = (try? Self.sha256(of: source)) ?? ""
        let item = QuarantineItem(id: UUID(), originalPath: path, signature: signature, date: Date(), size: size,
                                  sha256: hash, mode: mode)
        do {
            try fm.createDirectory(at: itemFolder(item.id), withIntermediateDirectories: true)
            try fm.moveItem(at: source, to: payload(item.id))
        } catch {
            try? fm.removeItem(at: itemFolder(item.id))
            throw QuarantineError.moveFailed(Self.reason(error, path: path))
        }
        // Read-only and never executable
        chmod(payload(item.id).path, 0o400)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(item).write(to: record(item.id))
        } catch {
            // Without its record the file would be invisible in quarantine and
            // couldn't be put back: undo the move instead
            let locked = payload(item.id)
            if let mode { chmod(locked.path, mode_t(mode)) }
            if (try? fm.moveItem(at: locked, to: source)) != nil {
                try? fm.removeItem(at: itemFolder(item.id))
                throw QuarantineError.moveFailed(error.localizedDescription)
            }
            // Couldn't put it back either (disk full?): leave it where it is,
            // safe, and say where
            chmod(locked.path, 0o400)
            throw QuarantineError.moveFailed("\(error.localizedDescription) It's kept at \(locked.path).")
        }
        return item
    }

    /// Puts the file back where it was (or next to it, if something new is
    /// there now). Returns where it went.
    @discardableResult
    func restore(_ item: QuarantineItem) throws -> String {
        let fm = FileManager.default
        var destination = URL(fileURLWithPath: item.originalPath)
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                let base = destination.deletingPathExtension().lastPathComponent
                let ext = destination.pathExtension
                var n = 2
                repeat {
                    let name = "\(base) (restored\(n > 2 ? " \(n - 1)" : ""))" + (ext.isEmpty ? "" : ".\(ext)")
                    destination = destination.deletingLastPathComponent().appendingPathComponent(name)
                    n += 1
                } while fm.fileExists(atPath: destination.path)
            }
            try fm.moveItem(at: payload(item.id), to: destination)
            // Its own permissions back (a script stays runnable, a private file private)
            chmod(destination.path, mode_t((item.mode ?? 0o644) & 0o7777))
            try? fm.removeItem(at: itemFolder(item.id))
            return destination.path
        } catch {
            chmod(payload(item.id).path, 0o400)
            throw QuarantineError.restoreFailed(Self.reason(error, path: item.originalPath))
        }
    }

    func delete(_ item: QuarantineItem) throws {
        chmod(payload(item.id).path, 0o600)
        try FileManager.default.removeItem(at: itemFolder(item.id))
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func reason(_ error: Error, path: String) -> String {
        let ns = error as NSError
        if ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError
            || (ns.underlyingErrors.first as NSError?)?.code == Int(EACCES)
            || (ns.underlyingErrors.first as NSError?)?.code == Int(EPERM) {
            return "macOS didn't allow it: the file's folder needs an administrator, or Dr. Mac needs Full Disk Access. You can delete it yourself from Finder."
        }
        if ns.code == NSFileNoSuchFileError || ns.code == NSFileReadNoSuchFileError {
            return "It isn't there any more."
        }
        return ns.localizedDescription
    }
}

/// The files the user trusts, saved as JSON
struct AllowListStore: Sendable {
    let file: URL

    func load() -> [AllowedFile] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([AllowedFile].self, from: data)) ?? []
    }

    func save(_ items: [AllowedFile]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(items).write(to: file, options: .atomic)
    }
}
