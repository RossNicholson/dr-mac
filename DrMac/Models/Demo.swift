import Foundation

/// Sample data for screenshots (`-demo YES` in Debug builds, and the screenshot tests)
extension AppState {
    enum DemoScene { case healthy, scanning, found }

    func loadDemo(_ scene: DemoScene = .healthy) {
        isDemo = true
        let now = Date()
        let home = NSHomeDirectory()
        definitions.setDemo(DefinitionsInfo(databases: [
            .init(name: "main", version: 63, signatures: 3_287_027, built: now.addingTimeInterval(-86400 * 40)),
            .init(name: "daily", version: 28_194, signatures: 355_842, built: now.addingTimeInterval(-3600 * 5)),
            .init(name: "bytecode", version: 339, signatures: 80, built: now.addingTimeInterval(-86400 * 60)),
        ]), lastCheck: now.addingTimeInterval(-1800))
        protection.setDemo(watching: true, checked: 14, last: ("Quarterly report.pdf", now.addingTimeInterval(-900)))

        let quarantined = QuarantineItem(id: UUID(), originalPath: home + "/Downloads/free-video-converter.dmg",
                                         signature: "Osx.Trojan.Generic-9962611-0", date: now.addingTimeInterval(-86400 * 2),
                                         size: 48_211_300, sha256: "demo1")
        let attachment = QuarantineItem(id: UUID(), originalPath: home + "/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/invoice_2211.zip",
                                        signature: "Win.Malware.Agent-6844432-0", date: now.addingTimeInterval(-86400 * 9),
                                        size: 182_400, sha256: "demo2")
        quarantine.setDemo(items: [quarantined, attachment],
                           allowed: [AllowedFile(sha256: "demo3", name: "keygen-tool.app", signature: "PUA.Osx.Tool.Keygen-1", date: now)])

        var records = [
            ScanRecord(kind: .quick, started: now.addingTimeInterval(-3600 * 3 - 94), finished: now.addingTimeInterval(-3600 * 3),
                       files: 8_412, bytes: 6_920_000_000, threats: [], errors: 0, denied: 0, cancelled: false),
            ScanRecord(kind: .watch, started: now.addingTimeInterval(-86400 * 2), finished: now.addingTimeInterval(-86400 * 2),
                       files: 1, bytes: 0, threats: [Detection(path: quarantined.originalPath, signature: quarantined.signature,
                                                               action: .quarantined(quarantined.id))],
                       errors: 0, denied: 0, cancelled: false),
            ScanRecord(kind: .full, scheduled: true, started: now.addingTimeInterval(-86400 * 6 - 3920), finished: now.addingTimeInterval(-86400 * 6),
                       files: 1_284_532, bytes: 212_400_000_000, threats: [], errors: 12, denied: 0, cancelled: false),
            ScanRecord(kind: .custom, label: "Mail Downloads", started: now.addingTimeInterval(-86400 * 9 - 4), finished: now.addingTimeInterval(-86400 * 9),
                       files: 37, bytes: 41_000_000, threats: [Detection(path: attachment.originalPath, signature: attachment.signature,
                                                                         action: .quarantined(attachment.id))],
                       errors: 0, denied: 0, cancelled: false),
        ]

        switch scene {
        case .healthy:
            break
        case .scanning:
            scan.setDemo(phase: .scanning(.full),
                         progress: .init(files: 412_380, bytes: 61_200_000_000,
                                         current: home + "/Library/Application Support/Code/User/workspaceStorage/state.vscdb",
                                         threats: [], errors: 3, total: 1_290_000),
                         started: now.addingTimeInterval(-1290))
        case .found:
            let found = [
                Detection(path: home + "/Downloads/Photos_2026.zip", signature: "Win.Trojan.Emotet-9953452-0", action: .quarantined(UUID())),
                Detection(path: home + "/Desktop/setup-helper.pkg", signature: "Osx.Malware.Adload-10011567-0"),
                Detection(path: home + "/Downloads/remote-viewer.dmg", signature: "PUA.Osx.Tool.RemoteAccess-1"),
            ]
            let record = ScanRecord(kind: .quick, started: now.addingTimeInterval(-118), finished: now, files: 9_204,
                                    bytes: 7_310_000_000, threats: found, errors: 0, denied: 0, cancelled: false)
            records.insert(record, at: 0)
            scan.setDemo(phase: .finished(record), progress: .init(), started: record.started)
        }
        history.setDemo(records)
    }
}
