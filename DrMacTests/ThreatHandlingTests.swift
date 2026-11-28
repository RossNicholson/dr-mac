import XCTest
@testable import DrMac

/// What happens to threats: auto-quarantine leaves unwanted apps alone, and
/// "Mark all as fine" / "Quarantine all" work through a whole list at once
@MainActor
final class ThreatHandlingTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DrMacThreats-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeState(autoQuarantine: Bool) -> AppState {
        let defaults = UserDefaults(suiteName: "DrMacThreats-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        settings.autoQuarantine = autoQuarantine
        return AppState(paths: ClamPaths(engine: ClamPaths.bundled.engine, support: folder.appendingPathComponent("Support")),
                        settings: settings)
    }

    private func file(_ name: String, _ contents: String = UUID().uuidString) throws -> String {
        let url = folder.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url.path
    }

    func testUnwantedAppsAreSpotted() {
        XCTAssertTrue(Detection(path: "/a", signature: "PUA.Win.Trojan.Xored-1").isUnwanted)
        XCTAssertTrue(Detection(path: "/a", signature: "pua.java.exploit.cve_2012_0501-1").isUnwanted)
        XCTAssertFalse(Detection(path: "/a", signature: "Win.Trojan.Agent-1").isUnwanted)
        XCTAssertFalse(Detection(path: "/a", signature: "Eicar-Test-Signature").isUnwanted)
    }

    func testAutoQuarantineLeavesUnwantedAppsForTheUser() async throws {
        let state = makeState(autoQuarantine: true)
        let bad = try file("bad.exe")
        let pua = try file("tool.app")
        let handled = await state.handle([
            Detection(path: bad, signature: "Win.Trojan.Agent-1"),
            Detection(path: pua, signature: "PUA.Win.Tool.Hacktool-1840"),
        ])
        guard case .quarantined = handled[0].action else { return XCTFail("real threat should be quarantined") }
        XCTAssertEqual(handled[1].action, .found)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bad))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pua))
    }

    func testMarkAllAsFine() async throws {
        let state = makeState(autoQuarantine: false)
        let a = try file("a.js"), b = try file("b.js")
        let found = [Detection(path: a, signature: "PUA.Win.Trojan.Xored-1"),
                     Detection(path: b, signature: "PUA.Win.Trojan.Xored-1"),
                     Detection(path: folder.appendingPathComponent("gone.js").path, signature: "PUA.Win.Trojan.Xored-1")]
        state.history.add(ScanRecord(kind: .full, started: Date(), finished: Date(), files: 3, bytes: 0,
                                     threats: found, errors: 0, denied: 0, cancelled: false))
        XCTAssertEqual(state.history.needsAttention.count, 3)

        await state.allowAll(state.history.needsAttention)

        XCTAssertTrue(state.history.needsAttention.isEmpty)
        XCTAssertEqual(state.quarantine.allowed.count, 2)
        XCTAssertEqual(state.history.records[0].threats.map(\.action), [.allowed, .allowed, .gone])
        XCTAssertTrue(FileManager.default.fileExists(atPath: a))

        // Trusted files aren't flagged again
        let again = await state.handle([Detection(path: a, signature: "PUA.Win.Trojan.Xored-1")])
        XCTAssertTrue(again.isEmpty)

        state.quarantine.removeAllAllowed()
        XCTAssertTrue(state.quarantine.allowed.isEmpty)
    }

    func testQuarantineAll() async throws {
        let state = makeState(autoQuarantine: false)
        let a = try file("a.bin"), b = try file("b.bin")
        state.history.add(ScanRecord(kind: .full, started: Date(), finished: Date(), files: 2, bytes: 0,
                                     threats: [Detection(path: a, signature: "Win.Trojan.Agent-1"),
                                               Detection(path: b, signature: "PUA.Win.Packer.MingwGcc-3")],
                                     errors: 0, denied: 0, cancelled: false))

        await state.quarantineAll(state.history.needsAttention)

        XCTAssertTrue(state.history.needsAttention.isEmpty)
        XCTAssertEqual(state.quarantine.items.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a))
        XCTAssertFalse(FileManager.default.fileExists(atPath: b))

        // Deleting them all marks every detection deleted, in one go
        state.deleteAllQuarantined()
        XCTAssertEqual(state.history.records[0].threats.map(\.action), [.deleted, .deleted])
    }
}
