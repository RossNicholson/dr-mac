import Foundation
import ServiceManagement

/// User settings, kept in UserDefaults
@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults
    /// Called after any change that affects the menu bar, the scanner or the watcher
    @ObservationIgnored var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showInMenuBar = defaults.object(forKey: "showInMenuBar") as? Bool ?? true
        watchEnabled = defaults.object(forKey: "watchEnabled") as? Bool ?? true
        watchedFolders = defaults.stringArray(forKey: "watchedFolders") ?? Self.defaultWatched
        autoQuarantine = defaults.object(forKey: "autoQuarantine") as? Bool ?? true
        detectPUA = defaults.bool(forKey: "detectPUA")
        scanArchives = defaults.object(forKey: "scanArchives") as? Bool ?? true
        maxFileSize = FileSizeLimit(rawValue: defaults.integer(forKey: "maxFileSizeMB")) ?? .standard
        keepScannerLoaded = defaults.bool(forKey: "keepScannerLoaded")
        autoUpdate = defaults.object(forKey: "autoUpdate") as? Bool ?? true
        schedule = ScanSchedule(rawValue: defaults.string(forKey: "schedule") ?? "") ?? .weekly
        scheduledKind = ScanKind(rawValue: defaults.string(forKey: "scheduledKind") ?? "") ?? .quick
        scheduleHour = defaults.object(forKey: "scheduleHour") as? Int ?? 12
        exclusions = defaults.stringArray(forKey: "exclusions") ?? []
        driveAction = DriveAction(rawValue: defaults.string(forKey: "driveAction") ?? "") ?? .ask
        fullScanIncludesDrives = defaults.object(forKey: "fullScanIncludesDrives") as? Bool ?? true
        ignoredDrives = defaults.stringArray(forKey: "ignoredDrives") ?? []
    }

    static let defaultWatched = ["~/Downloads", "~/Desktop"]

    var showInMenuBar: Bool { didSet { save(showInMenuBar, "showInMenuBar") } }

    /// Scan new files in the watched folders as they arrive
    var watchEnabled: Bool { didSet { save(watchEnabled, "watchEnabled") } }
    /// Stored with ~ so they follow the user's home folder
    var watchedFolders: [String] { didSet { save(watchedFolders, "watchedFolders") } }

    /// Move threats into quarantine straight away, rather than waiting to be asked
    var autoQuarantine: Bool { didSet { save(autoQuarantine, "autoQuarantine") } }

    /// Also flag adware, toolbars, hacking tools and other "potentially unwanted" apps
    var detectPUA: Bool { didSet { save(detectPUA, "detectPUA") } }
    var scanArchives: Bool { didSet { save(scanArchives, "scanArchives") } }
    var maxFileSize: FileSizeLimit { didSet { save(maxFileSize.rawValue, "maxFileSizeMB") } }
    /// Keep the definitions loaded (about 1.5 GB of memory) so scans start at once
    var keepScannerLoaded: Bool { didSet { save(keepScannerLoaded, "keepScannerLoaded") } }

    var autoUpdate: Bool { didSet { save(autoUpdate, "autoUpdate") } }

    var schedule: ScanSchedule { didSet { save(schedule.rawValue, "schedule") } }
    var scheduledKind: ScanKind { didSet { save(scheduledKind.rawValue, "scheduledKind") } }
    var scheduleHour: Int { didSet { save(scheduleHour, "scheduleHour") } }

    /// Folders and files every scan leaves out
    var exclusions: [String] { didSet { save(exclusions, "exclusions") } }

    /// What to do when a drive is plugged in
    var driveAction: DriveAction { didSet { save(driveAction.rawValue, "driveAction") } }
    /// Full scans also check the drives connected at the time
    var fullScanIncludesDrives: Bool { didSet { save(fullScanIncludesDrives, "fullScanIncludesDrives") } }
    /// Drives (by volume UUID) the user said not to ask about
    var ignoredDrives: [String] { didSet { save(ignoredDrives, "ignoredDrives") } }

    var scannerOptions: ScannerOptions {
        ScannerOptions(detectPUA: detectPUA, scanArchives: scanArchives, maxFileSizeMB: maxFileSize.rawValue)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }

    // MARK: - Open at login

    /// Set by SMAppService; read back from it so it matches System Settings
    private(set) var openAtLoginEnabled = AppSettings.openAtLogin
    private(set) var loginError: String?

    nonisolated static var openAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "macOS didn't allow that: \(error.localizedDescription)"
        }
        openAtLoginEnabled = Self.openAtLogin
    }
}

enum FileSizeLimit: Int, CaseIterable, Identifiable {
    case small = 25, standard = 100, large = 500, huge = 2000

    var id: Int { rawValue }
    var label: String { rawValue >= 1000 ? "\(rawValue / 1000) GB" : "\(rawValue) MB" }
}

enum DriveAction: String, CaseIterable, Identifiable {
    case ask, scan, nothing

    var id: String { rawValue }
    var label: String {
        switch self {
        case .ask: "Ask"
        case .scan: "Scan it"
        case .nothing: "Nothing"
        }
    }
}

enum ScanSchedule: String, CaseIterable, Identifiable {
    case off, daily, weekly

    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: "Off"
        case .daily: "Every day"
        case .weekly: "Every week"
        }
    }
}
