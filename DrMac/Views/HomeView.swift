import SwiftUI

/// The checkup: how the Mac is doing, protection, definitions, and the scans
struct HomeView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Screen {
            ScreenHeader(title: "Checkup", subtitle: "How your Mac is doing, and what Dr. Mac is keeping an eye on")
            FullDiskAccessBanner()

            if state.scan.isRunning {
                ScanningBlock()
            } else {
                HealthBlock(health: state.health)
                if state.health.isThreats {
                    ForEach(state.history.needsAttention.prefix(3)) { ThreatRow(detection: $0) }
                    if state.history.needsAttention.count > 3 {
                        GhostButton(title: "See all \(state.history.needsAttention.count)", symbol: "arrow.right") {
                            state.section = .history
                        }
                    }
                }
            }

            HStack(alignment: .top, spacing: 14) {
                ProtectionCard()
                DefinitionsCard()
            }
            .fixedSize(horizontal: false, vertical: true)

            SectionLabel(text: "Run a scan")
                .padding(.top, 6)
            ScanChoices()
        }
    }
}

/// Quick, full and choose-your-own scan cards
struct ScanChoices: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let ready = state.definitions.isReady && !state.scan.isRunning
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14),
                            GridItem(.flexible(), spacing: 14)], spacing: 14) {
            ScanCard(title: "Quick scan", detail: "Downloads, Desktop, mail attachments and the places malware hides to start at login. A minute or two.",
                     fill: AppColors.periwinkle, last: state.history.records.first { $0.kind == .quick && !$0.cancelled }) {
                state.section = .scan
                state.scan.start(.quick)
            }
            ScanCard(title: "Full scan", detail: state.settings.fullScanIncludesDrives
                     ? "Your home folder, apps and libraries, plus any external drives plugged in. Can take an hour or more."
                     : "Your home folder, apps and libraries: everything you and your apps can change. Can take an hour or more.",
                     fill: AppColors.butter, last: state.history.lastFullScan) {
                state.section = .scan
                state.scan.start(.full)
            }
            ScanCard(title: "Choose…", detail: "Pick files or folders to check, or drop them anywhere on this window or on the Dock icon.",
                     fill: AppColors.lilac, last: nil) {
                state.chooseAndScan?()
            }
        }
        .disabled(!ready)
        .opacity(ready ? 1 : 0.55)
    }
}

private struct ScanCard: View {
    let title: String
    let detail: String
    let fill: Color
    let last: ScanRecord?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Text(title)
                        .font(.display(22, relativeTo: .title2))
                        .textCase(.uppercase)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(AppColors.ink, in: Circle())
                }
                Text(detail)
                    .font(.mono(10.5))
                    .opacity(0.78)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let last {
                    Text("Last: \(Friendly.ago(last.finished))")
                        .font(.mono(9.5, weight: .medium))
                        .opacity(0.65)
                }
            }
            .foregroundStyle(AppColors.ink)
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .pastelCard(fill, radius: Radius.hero)
            .contentShape(RoundedRectangle(cornerRadius: Radius.hero))
        }
        .buttonStyle(PressableStyle())
    }
}

private struct ProtectionCard: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var settings = state.settings
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Watching new files")
                    .font(.mono(10, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(AppColors.secondaryText)
                Spacer()
                Toggle("", isOn: $settings.watchEnabled)
                    .toggleStyle(.houseSwitch)
                    .labelsHidden()
            }
            Text(state.protection.isWatching ? "On" : "Off")
                .font(.display(30, relativeTo: .title))
                .foregroundStyle(AppColors.text)
            Text(detail)
                .font(.mono(10.5))
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                ForEach(settings.watchedFolders, id: \.self) { folder in
                    TagPill(text: (folder as NSString).lastPathComponent, fill: AppColors.mint)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(radius: Radius.window)
    }

    private var detail: String {
        if !state.settings.watchEnabled {
            return "Turn this on and Dr. Mac checks every new file in these folders as it arrives."
        }
        if !state.definitions.isReady { return "Starts once the definitions have downloaded." }
        if let last = state.protection.lastChecked {
            return "\(state.protection.checkedToday) new file\(state.protection.checkedToday == 1 ? "" : "s") checked today. Last: \(last.name), \(Friendly.ago(last.date).lowercased())."
        }
        return "Every new file in these folders is checked as soon as it's finished downloading."
    }
}

private struct DefinitionsCard: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let defs = state.definitions
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Virus definitions")
                    .font(.mono(10, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(AppColors.secondaryText)
                Spacer()
                if defs.isUpdating {
                    ProgressView().controlSize(.small)
                } else {
                    RoundIconButton(symbol: "arrow.clockwise", size: 26, fill: AppColors.ground,
                                    foreground: AppColors.text, help: "Check for new definitions") { defs.update() }
                }
            }
            Text(defs.info.signatures > 0 ? defs.info.signatures.formatted() : "–")
                .font(.display(30, relativeTo: .title))
                .foregroundStyle(AppColors.text)
            Text(detail)
                .font(.mono(10.5))
                .foregroundStyle(defs.isOutdated || defs.engineOutdated ? AppColors.destructive : AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let daily = defs.info.daily {
                TagPill(text: "Daily \(daily.version)", fill: AppColors.butter)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(radius: Radius.window)
    }

    private var detail: String {
        let defs = state.definitions
        if !defs.isReady { return defs.isUpdating ? "Downloading…" : "Not downloaded yet." }
        var lines = ["Signatures, published by ClamAV \(Friendly.ago(defs.info.newest).lowercased()). Checked \(Friendly.ago(defs.lastCheck).lowercased())."]
        switch defs.lastOutcome {
        case .failed(let why): lines.append("Last check failed: \(why)")
        case .coolDown(let why): lines.append(why)
        default: break
        }
        if defs.engineOutdated {
            lines.append("A newer ClamAV engine is out. Update Dr. Mac to get it.")
        }
        return lines.joined(separator: " ")
    }
}
