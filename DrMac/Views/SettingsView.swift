import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var state
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private var driveDetail: String {
        switch state.settings.driveAction {
        case .ask: "Dr. Mac offers to check USB sticks and external drives when you plug them in. Time Machine drives are left alone."
        case .scan: "Dr. Mac checks USB sticks and external drives as soon as you plug them in. Time Machine drives are left alone."
        case .nothing: "Drives are only checked when you choose them, or in full scans while that's on below."
        }
    }

    var body: some View {
        @Bindable var settings = state.settings
        Screen {
            ScreenHeader(title: "Settings", subtitle: "How Dr. Mac looks after your Mac")

            // Protection
            SettingToggle(title: "Watch for new files",
                          detail: "Check every new file in these folders as soon as it's finished downloading or saving.",
                          isOn: $settings.watchEnabled) {
                FolderList(folders: $settings.watchedFolders, addTitle: "Watch another folder", chooseFiles: false)
            }
            SettingToggle(title: "Quarantine threats automatically",
                          detail: "Move threats into quarantine, where they can't run, when a scan finishes or as soon as a watched folder catches one. You can always put a file back. Unwanted apps are always left for you to decide. Off: Dr. Mac asks you each time.",
                          isOn: $settings.autoQuarantine)

            // Scheduled scans
            SettingCard(title: "Scheduled scan",
                        detail: scheduleDetail, below: {
                VStack(alignment: .leading, spacing: 10) {
                    PillPicker(selection: $settings.schedule, options: ScanSchedule.allCases, track: AppColors.ground) { $0.label }
                    if settings.schedule != .off {
                        HStack(spacing: 10) {
                            PillPicker(selection: $settings.scheduledKind, options: [ScanKind.quick, .full], track: AppColors.ground) { $0.title }
                            Picker("At", selection: $settings.scheduleHour) {
                                ForEach(0..<24, id: \.self) { hour in
                                    Text(Self.hourLabel(hour)).tag(hour)
                                }
                            }
                            .pickerStyle(.menu)
                            .font(.mono(11))
                            .frame(width: 130)
                        }
                    }
                }
            })

            // Drives
            SettingCard(title: "When a drive is connected",
                        detail: driveDetail, below: {
                VStack(alignment: .leading, spacing: 10) {
                    PillPicker(selection: $settings.driveAction, options: DriveAction.allCases, track: AppColors.ground) { $0.label }
                    if !settings.ignoredDrives.isEmpty {
                        Button {
                            settings.ignoredDrives = []
                        } label: {
                            Label("Ask again about \(settings.ignoredDrives.count == 1 ? "the drive" : "\(settings.ignoredDrives.count) drives") you said not to", systemImage: "arrow.uturn.backward")
                                .font(.mono(10.5, weight: .medium))
                                .foregroundStyle(AppColors.text)
                        }
                        .buttonStyle(.plain)
                    }
                }
            })
            SettingToggle(title: "Full scans include connected drives",
                          detail: "Full scans also check every external drive plugged in when they start. Big drives make them take much longer: turn this off to scan just the Mac. Time Machine drives are always left out.",
                          isOn: $settings.fullScanIncludesDrives)

            // Scanning
            SectionLabel(text: "Scanning")
                .padding(.top, 6)
            SettingToggle(title: "Look for unwanted apps too",
                          detail: "Also flag adware, browser hijackers, password crackers and remote-control tools. Expect false alarms: these checks often flag developer tools, game files and browser caches. Dr. Mac never quarantines them on its own, you decide.",
                          isOn: $settings.detectPUA)
            SettingToggle(title: "Look inside archives",
                          detail: "Open zip, rar, dmg, pkg and other archives and check what's inside them.",
                          isOn: $settings.scanArchives)
            SettingCard(title: "Largest file to check", detail: "Bigger files are only partly checked. Raising this makes scans slower.", below: {
                PillPicker(selection: $settings.maxFileSize, options: FileSizeLimit.allCases, track: AppColors.ground) { $0.label }
            })
            SettingToggle(title: "Keep the scanner ready",
                          detail: "Dr. Mac normally loads its scanner when it's needed and unloads it a few minutes later. Keeping it loaded makes scans start at once, but uses about 1.5 GB of memory all the time.",
                          isOn: $settings.keepScannerLoaded)
            SettingCard(title: "Leave out", detail: "Files and folders every scan skips.", below: {
                FolderList(folders: $settings.exclusions, addTitle: "Leave something out", chooseFiles: true)
            })
            AllowedList()

            // Definitions
            SectionLabel(text: "Virus definitions")
                .padding(.top, 6)
            SettingToggle(title: "Update automatically",
                          detail: "Check ClamAV's servers for new definitions every few hours. ClamAV publishes new ones several times a day.",
                          isOn: $settings.autoUpdate)

            // App
            SectionLabel(text: "Dr. Mac")
                .padding(.top, 6)
            SettingToggle(title: "Show in the menu bar",
                          detail: "See how your Mac is doing and start scans from the menu bar. Closing the window keeps Dr. Mac running up there, still watching and scanning on schedule.",
                          isOn: $settings.showInMenuBar)
            SettingToggle(title: "Open at login",
                          detail: settings.showInMenuBar ? "Start Dr. Mac quietly in the menu bar when you log in, so it's always watching." : "Start Dr. Mac when you log in.",
                          isOn: Binding(get: { settings.openAtLoginEnabled }, set: { settings.setOpenAtLogin($0) })) {
                if let error = settings.loginError {
                    SettingNote(error)
                }
            }
            UpdateBlock(updater: state.updater, app: .drMac)

            AboutBlock(version: version)
        }
    }

    private var scheduleDetail: String {
        guard state.settings.schedule != .off else { return "Dr. Mac can run a scan by itself every day or week, while it's running." }
        let next = state.scheduler.nextRun().map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "soon"
        return "Next: \(next). If your Mac is asleep or Dr. Mac isn't running then, it runs the next time it can."
    }

    static func hourLabel(_ hour: Int) -> String {
        var parts = DateComponents()
        parts.hour = hour
        let date = Calendar.current.date(from: parts) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// A list of folders (or files) with add and remove
private struct FolderList: View {
    @Binding var folders: [String]
    let addTitle: String
    let chooseFiles: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(folders, id: \.self) { folder in
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(AppColors.secondaryText)
                    Text(Friendly.shortPath((folder as NSString).expandingTildeInPath))
                        .font(.mono(11))
                        .foregroundStyle(AppColors.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        folders.removeAll { $0 == folder }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("Remove")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppColors.ground, in: RoundedRectangle(cornerRadius: Radius.small))
            }
            Button {
                choose()
            } label: {
                Label(addTitle, systemImage: "plus")
                    .font(.mono(10.5, weight: .medium))
                    .foregroundStyle(AppColors.text)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = chooseFiles
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        let home = NSHomeDirectory()
        for url in panel.urls {
            let path = url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
            if !folders.contains(path) { folders.append(path) }
        }
    }
}

/// Files the user marked as fine
private struct AllowedList: View {
    @Environment(AppState.self) private var state
    @State private var showAll = false
    @State private var confirmClear = false
    private static let shown = 8

    var body: some View {
        let allowed = state.quarantine.allowed
        SettingCard(title: "Trusted files",
                    detail: allowed.isEmpty ? "Files you mark as fine show up here, and Dr. Mac won't flag them again."
                        : "Dr. Mac won't flag these again, wherever they are. Remove one to have it checked again.",
                    below: {
            if !allowed.isEmpty {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(showAll ? allowed : Array(allowed.prefix(Self.shown))) { file in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(AppColors.secondaryText)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.name)
                                    .font(.mono(11))
                                    .foregroundStyle(AppColors.text)
                                Text(file.signature)
                                    .font(.mono(9.5))
                                    .foregroundStyle(AppColors.secondaryText)
                            }
                            Spacer()
                            Button {
                                state.quarantine.removeAllowed(file)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(AppColors.secondaryText)
                            }
                            .buttonStyle(.plain)
                            .help("Stop trusting this file")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppColors.ground, in: RoundedRectangle(cornerRadius: Radius.small))
                    }
                    if allowed.count > 1 {
                        HStack(spacing: 14) {
                            if allowed.count > Self.shown {
                                Button(showAll ? "Show fewer" : "Show all \(allowed.count)") {
                                    withAnimation(.snappy) { showAll.toggle() }
                                }
                            }
                            Button("Stop trusting all") { confirmClear = true }
                        }
                        .buttonStyle(.plain)
                        .font(.mono(10.5, weight: .medium))
                        .underline()
                        .foregroundStyle(AppColors.secondaryText)
                        .padding(.top, 4)
                    }
                }
            }
        })
        .confirmationDialog("Stop trusting \(allowed.count) files?", isPresented: $confirmClear) {
            Button("Stop trusting all", role: .destructive) { state.quarantine.removeAllAllowed() }
        } message: {
            Text("Dr. Mac will flag them again next time it finds them.")
        }
    }
}

private struct AboutBlock: View {
    @Environment(AppState.self) private var state
    let version: String

    var body: some View {
        SectionLabel(text: "About")
            .padding(.top, 6)
        HStack(spacing: 24) {
            Mascot(mood: .proud, size: 130, disc: .white.opacity(0.55))
            VStack(alignment: .leading, spacing: 6) {
                Text("Dr. Mac")
                    .font(.display(48, relativeTo: .largeTitle))
                    .textCase(.uppercase)
                Text("Version \(version)")
                    .font(.mono(11, weight: .medium))
                    .opacity(0.75)
                Text("Antivirus for your Mac. Free and open source.")
                    .font(.mono(11))
                    .opacity(0.8)
                HStack(spacing: 14) {
                    MonoLink(title: "Website", destination: URL(string: "https://rossnicholson.dev/drmac")!)
                    MonoLink(title: "Source code", destination: URL(string: "https://github.com/RossNicholson/dr-mac")!)
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(AppColors.ink)
        .padding(26)
        .pastelCard(AppColors.mint, radius: Radius.hero)

        HStack(alignment: .top, spacing: 10) {
            ColorBlockButton(title: "Get help", detail: "Bugs, questions and feature requests", fill: AppColors.periwinkle) {
                NSWorkspace.shared.open(URL(string: "https://rossnicholson.dev/support")!)
            }
            ColorBlockButton(title: "Email support", detail: "support@rossnicholson.dev", fill: AppColors.butter,
                             symbol: "envelope.fill") {
                NSWorkspace.shared.open(URL(string: "mailto:support@rossnicholson.dev")!)
            }
            ColorBlockButton(title: "Buy me a coffee", detail: AppInfo.drMac.coffeeLine, fill: AppColors.peach,
                             symbol: "cup.and.saucer.fill") {
                NSWorkspace.shared.open(URL(string: "https://buymeacoffee.com/rossnicholson")!)
            }
        }

        SectionLabel(text: "Powered by ClamAV")
            .padding(.top, 4)
        VStack(alignment: .leading, spacing: 10) {
            Text("Dr. Mac's scanner is ClamAV \(state.paths.engineVersion), the open-source antivirus engine from Cisco Talos. Dr. Mac is a friendly window on top of it: every scan is done by ClamAV, and the virus definitions come straight from ClamAV's servers.")
                .font(.mono(11))
                .foregroundStyle(AppColors.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("ClamAV is licensed under the GNU GPL v2. Dr. Mac includes Cisco's own unmodified build, only set up to run from inside the app. The full source of the included version is published with every Dr. Mac release. ClamAV is a trademark of Cisco Systems; Dr. Mac isn't made or endorsed by Cisco.")
                .font(.mono(10.5))
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                MonoLink(title: "clamav.net", destination: URL(string: "https://www.clamav.net")!)
                MonoLink(title: "ClamAV \(state.paths.engineVersion) source",
                         destination: URL(string: "https://github.com/Cisco-Talos/clamav/tree/clamav-\(state.paths.engineVersion)")!)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: Radius.window)

        SectionLabel(text: "Licence")
            .padding(.top, 4)
        VStack(alignment: .leading, spacing: 10) {
            Text("Dr. Mac is free software under the GNU General Public License, version 2 or later. You can use, study, share and change it. It comes with no warranty: no antivirus catches everything, so keep backups and keep macOS up to date.")
                .font(.mono(10.5))
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                MonoLink(title: "GPL v2", destination: URL(string: "https://www.gnu.org/licenses/old-licenses/gpl-2.0.html")!)
                Button("Show ClamAV's licence files") {
                    NSWorkspace.shared.selectFile(state.paths.licenses.appendingPathComponent("COPYING.txt").path, inFileViewerRootedAtPath: "")
                }
                .buttonStyle(.plain)
                .font(.mono(10.5, weight: .medium))
                .underline()
                .foregroundStyle(AppColors.text)
            }
            Text("Fonts: Barlow Condensed and Geist Mono, SIL Open Font License.")
                .font(.mono(10))
                .foregroundStyle(AppColors.secondaryText)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: Radius.window)
    }
}
