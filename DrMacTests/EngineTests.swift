import XCTest
@testable import DrMac

/// Parsing of ClamAV's output, the file walker, quarantine and the schedule
final class ParsingTests: XCTestCase {
    func testVerdicts() {
        XCTAssertEqual(Verdict.parse("/tmp/a.txt: OK"), .clean)
        XCTAssertEqual(Verdict.parse("/tmp/eicar.com: Eicar-Test-Signature FOUND\0"), .infected(signature: "Eicar-Test-Signature"))
        XCTAssertEqual(Verdict.parse("3: /tmp/odd: name: Win.Trojan.Agent-1 FOUND"), .infected(signature: "Win.Trojan.Agent-1"))
        XCTAssertEqual(Verdict.parse("/tmp/x: Access denied. ERROR"), .error("Access denied."))
        XCTAssertEqual(Verdict.parse(""), .error("No answer from the scanner"))
    }

    /// Privacy blocks are counted apart from real failures, so a dead scanner
    /// is never passed off as "macOS kept these files private"
    func testErrorsAreClassified() {
        XCTAssertTrue(Verdict.isPrivacyBlock("Can't open file or directory"))
        XCTAssertTrue(Verdict.isPrivacyBlock("File path check failure: Operation not permitted."))
        XCTAssertTrue(Verdict.isPrivacyBlock("Access denied."))
        XCTAssertFalse(Verdict.isPrivacyBlock("File path check failure: No such file or directory."))
        XCTAssertFalse(Verdict.isPrivacyBlock(ScannerError.notResponding.errorDescription!))

        let counter = ScanCounter()
        counter.finished("/a", size: 1, verdict: .clean)
        counter.finished("/b", size: 1, verdict: Verdict.parse("/b: Can't open file or directory ERROR"))
        counter.finished("/c", size: 1, verdict: .error(ScannerError.notResponding.errorDescription!))
        counter.finished("/d", size: 1, verdict: Verdict.parse("/d: Eicar-Test-Signature FOUND"))
        let snap = counter.snapshot
        XCTAssertEqual(snap.files, 4)
        XCTAssertEqual(snap.privateFiles, 1)
        XCTAssertEqual(snap.errors, 1)
        XCTAssertEqual(snap.threats.count, 1)

        XCTAssertFalse(counter.didScannerFail)
        counter.scannerFailed()
        XCTAssertTrue(counter.didScannerFail)
        XCTAssertTrue(counter.isCancelled)
    }

    /// History saved before privateFiles/scannerFailed existed still loads
    func testOldHistoryStillDecodes() throws {
        let old = """
        [{"id":"BDC8C9C7-9642-4770-84FB-BDEEEBF77D7C","kind":"full","scheduled":false,"started":"2026-11-28T13:23:03Z",
          "finished":"2026-11-28T13:32:23Z","files":10,"bytes":20,"threats":[],"errors":2,"denied":1,"cancelled":false}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = try decoder.decode([ScanRecord].self, from: Data(old.utf8))
        XCTAssertEqual(records.first?.privateFiles, nil)
        XCTAssertEqual(records.first?.incomplete, true)
    }

    func testDefinitionsHeader() throws {
        let db = try XCTUnwrap(DefinitionsInfo.parse(
            header: "ClamAV-VDB:25 Nov 2026 06-26 +0000:28194:355842:90:169109a1710abb698ce8bdd0e292576e:sig:svc.clamav-publisher:1764051959   ",
            name: "daily"))
        XCTAssertEqual(db.version, 28194)
        XCTAssertEqual(db.signatures, 355842)
        XCTAssertEqual(db.built, Date(timeIntervalSince1970: 1764051959))
        XCTAssertNil(DefinitionsInfo.parse(header: "not a cvd", name: "x"))
    }

    func testFreshclamReports() {
        let up = DefinitionsUpdater.report(status: 0, output: "daily.cvd database is up-to-date (version: 28194)")
        XCTAssertEqual(up.outcome, .upToDate)
        let updated = DefinitionsUpdater.report(status: 0, output: "daily.cvd updated (version: 28195, sigs: 1)")
        XCTAssertEqual(updated.outcome, .updated)
        let outdated = DefinitionsUpdater.report(status: 0, output: "WARNING: Your ClamAV installation is OUTDATED!\ndaily.cvd updated (version: 1, sigs: 1)")
        XCTAssertTrue(outdated.engineOutdated)
        let cool = DefinitionsUpdater.report(status: 59, output: "ERROR: You are on cool-down until after: 2026-11-28 14:00:00")
        if case .coolDown = cool.outcome {} else { XCTFail("expected cool-down") }
        let failed = DefinitionsUpdater.report(status: 52, output: "ERROR: Can't connect to port 443 of host database.clamav.net\nERROR: Update failed.")
        XCTAssertEqual(failed.outcome, .failed("Couldn't reach ClamAV's servers. Check your internet connection."))
    }

    func testFriendlyNames() {
        XCTAssertEqual(Friendly.threat("Win.Trojan.Agent-123"), "a trojan")
        XCTAssertEqual(Friendly.threat("Eicar-Test-Signature"), "the harmless EICAR test file")
        XCTAssertEqual(Friendly.threat("PUA.Osx.Adware.Genieo"), "a potentially unwanted app")
        XCTAssertEqual(Friendly.platform("Win.Trojan.Agent-123"), "Windows")
        XCTAssertEqual(Friendly.platform("Osx.Malware.Adload-1"), "Mac")
        XCTAssertNil(Friendly.platform("Eicar-Test-Signature"))
    }

    func testWalkerSkipsLinksEmptyFilesAndExclusions() throws {
        let root = try tempFolder()
        let fm = FileManager.default
        try "a".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try Data().write(to: root.appendingPathComponent("empty.txt"))
        try fm.createDirectory(at: root.appendingPathComponent("sub/deeper"), withIntermediateDirectories: true)
        try "b".write(to: root.appendingPathComponent("sub/deeper/b.txt"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: root.appendingPathComponent("skip"), withIntermediateDirectories: true)
        try "c".write(to: root.appendingPathComponent("skip/c.txt"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("link.txt"), withDestinationURL: root.appendingPathComponent("a.txt"))

        var seen: [String] = []
        let walker = FileWalker(skip: [root.appendingPathComponent("skip").path])
        walker.walk([root.path]) { path, _ in seen.append((path as NSString).lastPathComponent); return true }
        XCTAssertEqual(Set(seen), ["a.txt", "b.txt"])

        // A single file as a root
        seen = []
        walker.walk([root.appendingPathComponent("a.txt").path]) { path, _ in seen.append(path); return true }
        XCTAssertEqual(seen.count, 1)
    }

    func testWatcherIgnoresPartialDownloads() {
        XCTAssertFalse(FolderWatcher.isWorthScanning("/Users/x/Downloads/big.zip.crdownload", ignoring: []))
        XCTAssertFalse(FolderWatcher.isWorthScanning("/Users/x/Downloads/a.dmg.download/a.dmg", ignoring: []))
        XCTAssertFalse(FolderWatcher.isWorthScanning("/Users/x/Downloads/.DS_Store", ignoring: []))
        XCTAssertFalse(FolderWatcher.isWorthScanning("/Users/x/Downloads/q/file.pdf", ignoring: ["/Users/x/Downloads/q"]))
        XCTAssertTrue(FolderWatcher.isWorthScanning("/Users/x/Downloads/report.pdf", ignoring: []))
        // Hidden files are checked (malware hides droppers that way); Finder's own aren't
        XCTAssertTrue(FolderWatcher.isWorthScanning("/Users/x/Downloads/.agent", ignoring: []))
        XCTAssertFalse(FolderWatcher.isWorthScanning("/Users/x/Downloads/._report.pdf", ignoring: []))
        XCTAssertFalse(FolderWatcher.isWorthScanning("/Users/x/Downloads/.com.google.Chrome.a1B2c3", ignoring: []))
    }

    func testDrivesLeaveOutTheMacAndBackups() throws {
        let drives = Drives.connected()
        XCTAssertFalse(drives.contains { $0.path == "/" || $0.path.hasPrefix("/System") })
        XCTAssertFalse(drives.contains { Drives.isTimeMachine($0.path) })
        XCTAssertNil(Drives.describe(URL(fileURLWithPath: "/")))
        // A folder that looks like a Time Machine disk
        let root = try tempFolder()
        try Data().write(to: root.appendingPathComponent("backup_manifest.plist"))
        XCTAssertTrue(Drives.isTimeMachine(root.path))
    }

    func testOverLimitIsTooBigNotAThreat() {
        XCTAssertEqual(Verdict.parse("/a/big.dmg: Heuristics.Limits.Exceeded.MaxFileSize FOUND"), .tooBig)
        XCTAssertEqual(Verdict.parse("/a/x.zip: Heuristics.Limits.Exceeded.MaxScanSize FOUND"), .tooBig)
        XCTAssertEqual(Verdict.parse("/a/e.com: Eicar-Test-Signature FOUND"), .infected(signature: "Eicar-Test-Signature"))
    }

    func testLinkedRootIsFollowed() throws {
        let root = try tempFolder()
        let real = root.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try "a".write(to: real.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let link = root.appendingPathComponent("Downloads")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        var seen = 0
        FileWalker().walk([link.path]) { _, _ in seen += 1; return true }
        XCTAssertEqual(seen, 1)

        // An exclusion written through the link still applies
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Big"), withIntermediateDirectories: true)
        try "b".write(to: real.appendingPathComponent("Big/b.txt"), atomically: true, encoding: .utf8)
        var names: [String] = []
        FileWalker(skip: [link.appendingPathComponent("Big").path]).walk([link.path]) { path, _ in
            names.append((path as NSString).lastPathComponent); return true
        }
        XCTAssertEqual(names, ["a.txt"])
    }

    func testQuarantineRoundTrip() throws {
        let root = try tempFolder()
        let store = QuarantineStore(folder: root.appendingPathComponent("Q"))
        let original = root.appendingPathComponent("bad.bin")
        try "payload".write(to: original, atomically: true, encoding: .utf8)

        chmod(original.path, 0o750)
        let item = try store.add(path: original.path, signature: "Test.Sig")
        XCTAssertEqual(item.mode, 0o750)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(store.list().map(\.id), [item.id])
        XCTAssertEqual(item.sha256.count, 64)

        // Something new took its place: restore beside it
        try "new".write(to: original, atomically: true, encoding: .utf8)
        let back = try store.restore(item)
        XCTAssertTrue(back.hasSuffix("bad (restored).bin"))
        XCTAssertEqual(try String(contentsOfFile: back, encoding: .utf8), "payload")
        // Its permissions come back with it
        let mode = (try FileManager.default.attributesOfItem(atPath: back)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o750)
        XCTAssertTrue(store.list().isEmpty)

        let again = try store.add(path: back, signature: "Test.Sig")
        try store.delete(again)
        XCTAssertTrue(store.list().isEmpty)
    }

    func testScheduleSlots() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let base = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 10)))
        // Daily at noon: at 10:00 the last slot is yesterday's
        let daily = try XCTUnwrap(Scheduler.lastSlot(.daily, hour: 12, lastRun: base, now: base, calendar: calendar))
        XCTAssertEqual(calendar.component(.day, from: daily), 27)
        // Weekly: due a week after the last run
        XCTAssertNil(Scheduler.lastSlot(.weekly, hour: 12, lastRun: base, now: base.addingTimeInterval(86400 * 3), calendar: calendar))
        XCTAssertNotNil(Scheduler.lastSlot(.weekly, hour: 12, lastRun: base, now: base.addingTimeInterval(86400 * 8), calendar: calendar))
        XCTAssertNil(Scheduler.lastSlot(.off, hour: 12, lastRun: base, now: base, calendar: calendar))
    }

    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DrMacTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

/// Runs the bundled ClamAV for real. Needs the definitions Dr. Mac downloads
/// (Application Support/Dr. Mac/Definitions); skipped without them.
final class ScannerTests: XCTestCase {
    func testScannerFindsEicar() async throws {
        let real = ClamPaths.bundled
        guard DefinitionsInfo.read(from: real.definitions).isComplete else {
            throw XCTSkip("No definitions downloaded yet")
        }
        // Own folder (config, socket) with the real definitions linked in
        let support = URL(fileURLWithPath: "/tmp/drmac-test-\(getpid())")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: support.appendingPathComponent("Definitions"), withDestinationURL: real.definitions)
        addTeardownBlock { try? FileManager.default.removeItem(at: support) }
        let paths = ClamPaths(engine: real.engine, support: support)

        let eicar = support.appendingPathComponent("eicar.com")
        let encoded = "WDVPIVAlQEFQWzRcUFpYNTQoUF4pN0NDKTd9JEVJQ0FSLVNUQU5EQVJELUFOVElWSVJVUy1URVNULUZJTEUhJEgrSCo="
        try XCTUnwrap(Data(base64Encoded: encoded)).write(to: eicar)
        let clean = support.appendingPathComponent("clean.txt")
        try "just text".write(to: clean, atomically: true, encoding: .utf8)

        let daemon = ScanDaemon(paths: paths)
        let client = try await daemon.acquire()
        XCTAssertEqual(client.scan(eicar.path), .infected(signature: "Eicar-Test-Signature"))
        XCTAssertEqual(client.scan(clean.path), .clean)
        if case .error = client.scan(support.appendingPathComponent("missing").path) {} else { XCTFail("expected an error") }
        await daemon.release()
        await daemon.stop()
        let running = await daemon.isRunning
        XCTAssertFalse(running)
    }

    func testFreshclamRuns() throws {
        let paths = ClamPaths.bundled
        let process = Process()
        process.executableURL = paths.freshclam
        process.arguments = ["--help"]
        process.environment = paths.environment
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertTrue(text.contains("Database Updater \(ClamPaths.clamAVVersion)"), text)
    }
}
