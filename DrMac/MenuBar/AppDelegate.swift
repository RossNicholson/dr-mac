import AppKit
import SwiftUI
import UserNotifications

/// Owns the main window and the menu bar item. With the menu bar item on,
/// closing the window keeps Dr. Mac running there (no Dock icon) so it can
/// keep watching folders and run scheduled scans; with it off, closing the
/// window quits, like a normal app.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let state = AppState()
    private var window: NSWindow?
    private var statusBar: StatusBarController?
    private var pendingOpen: [String] = []
    private var launched = false
    private var termSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        state.openWindow = { [weak self] section in self?.show(section) }
        state.chooseAndScan = { [weak self] in self?.chooseAndScan() }
        state.settings.onChange = { [weak self] in self?.applySettings() }

        // Don't open windows or start anything when hosting unit tests
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        // Two copies (say, one in Applications and one somewhere else) would
        // share one scanner socket and fight over it: hand over and leave
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            handOver(to: other)
            return
        }

        UNUserNotificationCenter.current().delegate = self
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        #if DEBUG
        // `-demo YES`: sample data for screenshots, no engine
        if UserDefaults.standard.bool(forKey: "demo") {
            state.loadDemo()
            applySettings()
            show(nil)
            return
        }
        #endif
        state.startServices()
        #if DEBUG
        // `-simulateDrive /Volumes/Name`: act as if that drive was just plugged in
        if let path = UserDefaults.standard.string(forKey: "simulateDrive"),
           let drive = Drives.describe(URL(fileURLWithPath: path)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [state] in state.driveConnected(drive) }
        }
        #endif
        stopCleanlyOnSIGTERM()
        applySettings()
        Notifier.requestPermission()
        Task { await state.updater.checkSilent() }
        launched = true
        // Opened at login: start quietly in the menu bar
        if state.settings.showInMenuBar, Self.launchedAtLogin, pendingOpen.isEmpty {
            NSApp.setActivationPolicy(.accessory)
        } else {
            show(nil)
        }
        if !pendingOpen.isEmpty {
            state.scanDropped(pendingOpen)
            pendingOpen = []
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.stopServices()
    }

    /// Passes any files on to the copy that's already running and brings its
    /// window up (a reopen, which works even when it's only in the menu bar),
    /// then quits once that's done
    private func handOver(to other: NSRunningApplication) {
        guard let url = other.bundleURL else { exit(0) }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let done: @Sendable (NSRunningApplication?, Error?) -> Void = { _, _ in
            DispatchQueue.main.async { exit(0) }
        }
        if pendingOpen.isEmpty {
            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: done)
        } else {
            NSWorkspace.shared.open(pendingOpen.map { URL(fileURLWithPath: $0) }, withApplicationAt: url,
                                    configuration: config, completionHandler: done)
        }
        // Never linger if Launch Services doesn't answer
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { exit(0) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { show(nil) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !state.settings.showInMenuBar
    }

    /// Quitting mid-scan loses the results, so ask first
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state.scan.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Dr. Mac is still scanning"
        alert.informativeText = "Quitting now stops the scan partway, and you won't see what it found. Let it finish first?"
        alert.addButton(withTitle: "Keep Scanning")
        alert.addButton(withTitle: "Quit Anyway")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    /// Files and folders dropped on the Dock icon or opened with Dr. Mac
    func application(_ application: NSApplication, open urls: [URL]) {
        let paths = urls.filter(\.isFileURL).map(\.path)
        guard launched else { pendingOpen += paths; return }
        show(.scan)
        state.scanDropped(paths)
    }

    /// Finder: Services > Scan with Dr. Mac
    @objc func scanFiles(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        show(.scan)
        state.scanDropped(urls.map(\.path))
    }

    func chooseAndScan() {
        show(.scan)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Scan"
        panel.message = "Choose files or folders for Dr. Mac to check"
        if panel.runModal() == .OK {
            state.scanDropped(panel.urls.map(\.path))
        }
    }

    /// `kill` (or a shutdown script) sends SIGTERM, which skips
    /// applicationWillTerminate: stop clamd before going
    private func stopCleanlyOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.state.stopServices()
            exit(0)
        }
        source.resume()
        termSignal = source
    }

    // MARK: - Main window

    func show(_ section: AppSection?) {
        if let section { state.section = section }
        NSApp.setActivationPolicy(.regular)
        let window = self.window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() -> NSWindow {
        let content = ContentView()
            .environment(state)
            .frame(minWidth: 880, minHeight: 620)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Dr. Mac"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.contentMinSize = NSSize(width: 880, height: 620)
        window.delegate = self
        if !window.setFrameUsingName("MainWindow") { window.center() }
        window.setFrameAutosaveName("MainWindow")
        return window
    }

    func windowWillClose(_ notification: Notification) {
        if state.settings.showInMenuBar {
            DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        }
    }

    // MARK: - Settings

    private func applySettings() {
        if state.settings.showInMenuBar {
            if statusBar == nil { statusBar = StatusBarController(state: state) }
        } else {
            statusBar?.remove()
            statusBar = nil
            if window?.isVisible != true, launched { show(nil) }
        }
        state.applySettings()
    }

    /// Whether macOS opened us as a login item
    private static var launchedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.eventID == kAEOpenApplication,
           event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            return true
        }
        return AppSettings.openAtLogin && ProcessInfo.processInfo.systemUptime < 180
    }
}

// MARK: - Notification buttons

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Show them even while Dr. Mac is in front
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let drive = response.notification.request.content.userInfo["drive"] as? String
        completionHandler()
        Task { @MainActor in
            if let drive {
                switch action {
                case Notifier.scanAction:
                    self.state.scanDrive(id: drive)
                    self.show(.scan)
                case Notifier.ignoreAction:
                    self.state.ignoreDrive(id: drive)
                case UNNotificationDismissActionIdentifier:
                    break
                default:
                    self.show(.scan)            // the card there offers it again
                }
            } else if action == UNNotificationDefaultActionIdentifier {
                self.show(nil)
            }
        }
    }
}
