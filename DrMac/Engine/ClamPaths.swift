import Foundation

/// Where everything lives: the ClamAV copy inside the app, and Dr. Mac's own
/// folder in Application Support (definitions, quarantine, history, configs)
struct ClamPaths: Sendable {
    /// Contents/Resources/clamav (bin, lib, certs, licenses)
    let engine: URL
    /// ~/Library/Application Support/Dr. Mac
    let support: URL

    static let bundled = ClamPaths(
        engine: Bundle.main.resourceURL!.appendingPathComponent("clamav"),
        support: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dr. Mac")
    )

    var clamd: URL { engine.appendingPathComponent("bin/clamd") }
    var freshclam: URL { engine.appendingPathComponent("bin/freshclam") }
    var clamscan: URL { engine.appendingPathComponent("bin/clamscan") }
    var lib: URL { engine.appendingPathComponent("lib") }
    var certs: URL { engine.appendingPathComponent("certs") }
    var licenses: URL { engine.appendingPathComponent("licenses") }

    var definitions: URL { support.appendingPathComponent("Definitions") }
    var quarantine: URL { support.appendingPathComponent("Quarantine") }
    var history: URL { support.appendingPathComponent("history.json") }
    var allowList: URL { support.appendingPathComponent("allowed.json") }
    var clamdConf: URL { support.appendingPathComponent("clamd.conf") }
    var freshclamConf: URL { support.appendingPathComponent("freshclam.conf") }
    var clamdPid: URL { support.appendingPathComponent("clamd.pid") }

    /// Unix socket paths can't be longer than 103 bytes. The support folder is
    /// normally fine; a very long home folder path falls back to the temp folder.
    var socket: URL {
        let preferred = support.appendingPathComponent("clamd.sock")
        if preferred.path.utf8.count < 100 { return preferred }
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("drmac-\(getuid()).sock")
    }

    /// The bundled engine's version, e.g. "1.5.5"
    var engineVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "ClamAVVersion") as? String ?? Self.clamAVVersion
    }
    static let clamAVVersion = "1.5.5"

    /// What every ClamAV program needs in its environment: where its certificate
    /// lives (to check signed definitions) and where RAR support is
    var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["CVD_CERTS_DIR"] = certs.path
        env["LD_LIBRARY_PATH"] = lib.path
        return env
    }

    func makeFolders() throws {
        for url in [support, definitions, quarantine] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

/// How the scanner is set up; written to clamd.conf each time it starts
struct ScannerOptions: Equatable, Sendable {
    var detectPUA = false
    var scanArchives = true
    /// Largest file (in MB) the scanner reads fully
    var maxFileSizeMB = 100

    func clamdConfig(paths: ClamPaths) -> String {
        let threads = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
        let maxScan = max(400, maxFileSizeMB * 4)
        return """
        # Written by Dr. Mac each time the scanner starts. Changes here are replaced.
        DatabaseDirectory \(paths.definitions.path)
        LocalSocket \(paths.socket.path)
        LocalSocketMode 600
        PidFile \(paths.clamdPid.path)
        Foreground yes
        LogTime no
        LogVerbose no
        ConcurrentDatabaseReload no
        MaxThreads \(threads)
        MaxQueue 200
        ReadTimeout 180
        CommandReadTimeout 30
        IdleTimeout 60
        SelfCheck 3600
        FollowFileSymlinks no
        FollowDirectorySymlinks no
        CrossFilesystems yes
        DetectPUA \(detectPUA ? "yes" : "no")
        ScanArchive \(scanArchives ? "yes" : "no")
        MaxFileSize \(maxFileSizeMB)M
        MaxScanSize \(maxScan)M
        AlertExceedsMax yes
        """
    }
}

func freshclamConfig(paths: ClamPaths) -> String {
    """
    # Written by Dr. Mac before each update. Changes here are replaced.
    DatabaseDirectory \(paths.definitions.path)
    DatabaseMirror database.clamav.net
    CVDCertsDirectory \(paths.certs.path)
    LogTime no
    Bytecode yes
    ConnectTimeout 30
    ReceiveTimeout 300
    """
}
