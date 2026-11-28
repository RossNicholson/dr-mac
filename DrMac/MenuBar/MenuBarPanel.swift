import SwiftUI

/// What drops down from the menu bar: how the Mac is doing, any scan in
/// progress, and shortcuts into the main window
struct MenuBarPanel: View {
    @Environment(AppState.self) private var state
    let close: () -> Void
    @State private var showingAbout = false

    var body: some View {
        let health = state.health
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(title: "Dr. Mac", subtitle: subtitle) {
                Mascot(mood: state.scan.isRunning ? .working : health.mood, size: PanelMetrics.mascot, disc: AppColors.mint)
            } actions: {
                HeaderRefreshButton(isRefreshing: state.definitions.isUpdating) {
                    state.definitions.update()
                }
                .help("Check for new definitions")
                HeaderIconButton(symbol: "gearshape", help: "Settings") { open(.settings) }
                HeaderIconButton(symbol: "info", help: "About & help") {
                    showingAbout.toggle()
                }
                .popover(isPresented: $showingAbout, arrowEdge: .bottom) {
                    AboutPopover(app: .drMac) { Mascot(mood: .proud, size: 56, disc: AppColors.mint) }
                }
            }

            VStack(spacing: 8) {
                if state.scan.isRunning {
                    ScanningBlock(compact: true)
                } else {
                    HealthBlock(health: health, compact: true) {
                        open(health == .gettingReady ? .home : (health.isThreats ? .history : .home))
                    }
                }

                HStack(spacing: 8) {
                    MiniStat(label: "Last scan", value: state.history.lastScan.map { Friendly.ago($0.finished) } ?? "Never")
                    MiniStat(label: "Definitions checked", value: definitionsValue)
                }
                WatchRow()

                if !state.scan.isRunning {
                    PillButton(title: "Quick scan", symbol: "magnifyingglass", circle: AppColors.periwinkle) {
                        open(.scan)
                        state.scan.start(.quick)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
                    .disabled(!state.definitions.isReady)
                }

                HStack(spacing: 8) {
                    QuickButton(title: "Full scan", symbol: "internaldrive.fill", tint: AppColors.butter) {
                        open(.scan)
                        state.scan.start(.full)
                    }
                    .disabled(state.scan.isRunning || !state.definitions.isReady)
                    QuickButton(title: "Scan files", symbol: "doc.viewfinder.fill", tint: AppColors.lilac) {
                        close()
                        (NSApp.delegate as? AppDelegate)?.chooseAndScan()
                    }
                    .disabled(state.scan.isRunning || !state.definitions.isReady)
                    QuickButton(title: "Quarantine", symbol: "cross.case.fill", tint: AppColors.peach) { open(.quarantine) }
                }
            }
            .padding(.horizontal, PanelMetrics.inset)
            .padding(.bottom, 12)

            Spacer(minLength: 0)
            PanelFooter {
                FooterButton(title: "Open Dr. Mac", symbol: "arrow.up.right") { open(nil) }
            }
        }
        .menuBarPanel()
    }

    /// When Dr. Mac last got through to ClamAV (the files themselves can be
    /// days old when ClamAV hasn't published anything newer)
    private var definitionsValue: String {
        let d = state.definitions
        if d.isUpdating { return "Updating…" }
        if !d.isReady { return "–" }
        if d.isOutdated { return "Out of date" }
        return d.lastSuccess.map { Friendly.ago($0) } ?? "Not yet"
    }

    private var subtitle: String {
        if state.definitions.isUpdating { return "Updating…" }
        if state.protection.isWatching { return "On guard" }
        return state.definitions.isReady ? "Antivirus" : "Getting ready"
    }

    private func open(_ section: AppSection?) {
        close()
        state.openWindow?(section)
    }
}

extension Health {
    var isThreats: Bool { if case .threats = self { true } else { false } }
}

private struct MiniStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.mono(9, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(AppColors.secondaryText)
            Text(value)
                .font(.mono(11, weight: .medium))
                .foregroundStyle(AppColors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: Radius.small)
        .accessibilityElement(children: .combine)
    }
}

/// Folder watching on/off, right in the panel
private struct WatchRow: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var settings = state.settings
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Watch new files")
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                Text(detail)
                    .font(.mono(9.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Toggle("", isOn: $settings.watchEnabled)
                .toggleStyle(.houseSwitch)
                .labelsHidden()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .card(radius: Radius.small)
    }

    private var detail: String {
        guard state.settings.watchEnabled else { return "Off" }
        let checked = state.protection.checkedToday
        if checked > 0 { return "\(checked) checked today" }
        return state.settings.watchedFolders.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
    }
}

struct QuickButton: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.mono(9.5, weight: .medium))
            }
            .foregroundStyle(AppColors.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(tint, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(RoundedRectangle(cornerRadius: Radius.small))
        }
        .buttonStyle(PressableStyle())
    }
}
