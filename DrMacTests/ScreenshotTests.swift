import SwiftUI
import XCTest
@testable import DrMac

/// Renders every screen, the menu bar panel, the mascot, the social card and
/// the app icon with demo data. Skipped unless SCREENSHOTS (or ICON_DIR) names
/// an output folder: `make screenshots`, `make icon`.
@MainActor
final class ScreenshotTests: XCTestCase {
    private func outputFolder(_ variable: String) throws -> URL {
        guard let dir = ProcessInfo.processInfo.environment[variable], !dir.isEmpty else {
            throw XCTSkip("Set \(variable) to render")
        }
        let url = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Demo state in a throwaway folder, so nothing real is read or written
    private func demoState(_ scene: AppState.DemoScene = .healthy, section: AppSection = .home) -> AppState {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("DrMacShots-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "DrMacShots-\(UUID().uuidString)")!
        let state = AppState(paths: ClamPaths(engine: ClamPaths.bundled.engine, support: support),
                             settings: AppSettings(defaults: defaults))
        state.loadDemo(scene)
        state.hasFullDiskAccess = true
        state.section = section
        return state
    }

    func testRenderScreens() throws {
        let out = try outputFolder("SCREENSHOTS")
        let shots: [(AppSection, AppState.DemoScene, String)] = [
            (.home, .healthy, "home"), (.scan, .healthy, "scan"), (.scan, .scanning, "scanning"),
            (.scan, .found, "found"), (.quarantine, .healthy, "quarantine"), (.history, .healthy, "history"),
            (.settings, .healthy, "settings"),
        ]
        for (section, scene, name) in shots {
            for dark in [false, true] {
                let state = demoState(scene, section: section)
                let view = ContentView().environment(state).frame(width: 1040, height: 720)
                try Snapshot.png(view, size: NSSize(width: 1040, height: 720), dark: dark,
                                 to: out.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
            }
        }
    }

    func testRenderPanel() throws {
        let out = try outputFolder("SCREENSHOTS")
        for (scene, name) in [(AppState.DemoScene.healthy, "panel"), (.scanning, "panel-scanning")] {
            for dark in [false, true] {
                let state = demoState(scene)
                try Snapshot.panel(dark: dark, to: out.appendingPathComponent("\(name)\(dark ? "-dark" : "").png")) {
                    MenuBarPanel(close: {}).environment(state)
                }
            }
        }
    }

    func testRenderMascotAndOG() throws {
        let out = try outputFolder("SCREENSHOTS")
        let moods: [(Mascot.Mood, String)] = [(.happy, "happy"), (.working, "working"), (.proud, "proud"), (.worried, "worried"), (.sleepy, "sleepy")]
        for (mood, name) in moods {
            try Snapshot.png(Mascot(mood: mood, size: 280, disc: AppColors.mint), size: NSSize(width: 280, height: 280),
                             to: out.appendingPathComponent("mascot-\(name).png"), transparent: true)
        }
        try Snapshot.panel(to: out.appendingPathComponent("panel-about.png")) {
            AboutPopover(app: .drMac, hidingInstalledApps: false) { Mascot(mood: .proud, size: 56, disc: AppColors.mint) }
        }
        let og = HStack(spacing: 56) {
            Mascot(mood: .happy, size: 300, disc: .white.opacity(0.55))
            VStack(alignment: .leading, spacing: 14) {
                Text("Dr. Mac")
                    .font(.display(118))
                    .textCase(.uppercase)
                Text("Antivirus for your Mac.\nFree and open source.")
                    .font(.mono(25))
                    .opacity(0.8)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(AppColors.ink)
        .padding(.horizontal, 80)
        .frame(width: 1200, height: 630)
        .background(AppColors.mint)
        try Snapshot.png(og, size: NSSize(width: 1200, height: 630), to: out.appendingPathComponent("og-image.png"), exactPixels: true)
    }

    /// The app icon at every size
    func testAppIcon() throws {
        let dir = try outputFolder("ICON_DIR")
        let sizes: [(String, CGFloat)] = [
            ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
            ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
            ("icon_512x512", 512), ("icon_512x512@2x", 1024),
        ]
        for (name, pixels) in sizes {
            try Snapshot.png(AppIconView().frame(width: pixels, height: pixels), size: NSSize(width: pixels, height: pixels),
                             to: dir.appendingPathComponent("\(name).png"), transparent: true, exactPixels: true)
        }
    }
}
