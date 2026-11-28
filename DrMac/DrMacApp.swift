import SwiftUI
import UniformTypeIdentifiers

@main
struct DrMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The main window and the menu bar item are managed by AppDelegate, so
        // Dr. Mac can keep running in the menu bar with its window closed.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appInfo) {
                    Button("About Dr. Mac") { appDelegate.show(.settings) }
                }
                CommandGroup(replacing: .newItem) {
                    Button("Scan Files…") { appDelegate.chooseAndScan() }
                        .keyboardShortcut("o", modifiers: .command)
                }
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { appDelegate.show(.settings) }
                        .keyboardShortcut(",", modifiers: .command)
                }
                CommandMenu("Go") {
                    ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                        Button(section.title) { appDelegate.show(section) }
                            .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    }
                }
            }
    }
}

struct ContentView: View {
    @Environment(AppState.self) private var state
    @State private var dropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppColors.ground)
        .ignoresSafeArea(.container, edges: .top)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshPermissions()
            state.quarantine.refresh()
        }
        // Drop files or folders anywhere in the window to scan them
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            DropLoader.load(providers) { paths in state.scanDropped(paths) }
            return true
        }
        .overlay {
            if dropTargeted { DropOverlay() }
        }
    }

    @ViewBuilder private var detail: some View {
        switch state.section {
        case .home: HomeView()
        case .scan: ScanView()
        case .quarantine: QuarantineView()
        case .history: HistoryView()
        case .settings: SettingsView()
        }
    }
}

extension AppState {
    /// Files dropped on the window or the Dock icon, or sent from Finder
    func scanDropped(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        section = .scan
        if scan.isRunning {
            // Never drop them: they're checked as soon as this scan ends
            queuedPaths += paths.filter { !queuedPaths.contains($0) }
            queuedAfter = scan.started
        } else {
            scan.start(.custom, paths: paths + queuedPaths.filter { !paths.contains($0) })
            queuedPaths = []
        }
    }

    func scanQueued() {
        guard !queuedPaths.isEmpty, !scan.isRunning else { return }
        let paths = queuedPaths
        queuedPaths = []
        queuedAfter = nil
        scan.start(.custom, paths: paths)
    }
}

enum DropLoader {
    static func load(_ providers: [NSItemProvider], then: @escaping @MainActor ([String]) -> Void) {
        let group = DispatchGroup()
        let collected = PathBox()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collected.add(url.path) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let paths = collected.paths
            MainActor.assumeIsolated { then(paths) }
        }
    }
}

private final class PathBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ path: String) { lock.lock(); items.append(path); lock.unlock() }
    var paths: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

private struct DropOverlay: View {
    var body: some View {
        ZStack {
            AppColors.ground.opacity(0.85)
            VStack(spacing: 14) {
                Mascot(mood: .happy, size: 120, disc: AppColors.mint)
                Text("Drop to scan")
                    .font(.display(34, relativeTo: .largeTitle))
                    .textCase(.uppercase)
                    .foregroundStyle(AppColors.text)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.hero)
                .strokeBorder(AppColors.solid, style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
                .padding(14)
        }
        .allowsHitTesting(false)
    }
}

struct Sidebar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Mascot(mood: state.scan.isRunning ? .working : .happy, size: 40, disc: AppColors.mint)
                Text("Dr. Mac")
                    .font(.display(26, relativeTo: .title))
                    .textCase(.uppercase)
                    .foregroundStyle(AppColors.text)
            }
            .padding(.top, 46)
            .padding(.bottom, 18)
            .padding(.horizontal, 6)

            ForEach(AppSection.allCases.filter { $0 != .settings }) { section in
                SidebarRow(section: section, badge: badge(for: section))
            }

            Spacer()

            if state.scan.isRunning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(state.scan.runningKind?.title ?? "Scanning")
                        .font(.mono(10.5, weight: .medium))
                        .foregroundStyle(AppColors.secondaryText)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            } else if state.definitions.isUpdating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Updating definitions")
                        .font(.mono(10.5, weight: .medium))
                        .foregroundStyle(AppColors.secondaryText)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }
            SidebarRow(section: .settings, badge: nil)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
        .frame(width: 214)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(AppColors.surface.opacity(0.55))
        .overlay(alignment: .trailing) {
            Rectangle().fill(AppColors.hairline).frame(width: 1)
        }
    }

    private func badge(for section: AppSection) -> String? {
        switch section {
        case .quarantine: state.quarantine.items.isEmpty ? nil : "\(state.quarantine.items.count)"
        case .history:
            state.history.needsAttention.isEmpty ? nil : "\(state.history.needsAttention.count)"
        default: nil
        }
    }
}

private struct SidebarRow: View {
    @Environment(AppState.self) private var state
    let section: AppSection
    let badge: String?
    @State private var hovered = false

    var body: some View {
        let selected = state.section == section
        Button {
            state.section = section
        } label: {
            HStack(spacing: 10) {
                SymbolTile(symbol: section.symbol, fill: section.tint, size: 26)
                Text(section.title)
                    .font(.mono(12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? AppColors.onSolid : AppColors.text)
                Spacer(minLength: 0)
                if let badge {
                    Text(badge)
                        .font(.mono(10, weight: .semibold))
                        .foregroundStyle(AppColors.ink)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(section.tint, in: Capsule())
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(selected ? AppColors.solid : (hovered ? AppColors.surfaceHover : .clear))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Shown at the top of screens whose results improve with Full Disk Access
struct FullDiskAccessBanner: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if !state.hasFullDiskAccess {
            HStack(spacing: 14) {
                SymbolTile(symbol: "lock.open.fill", fill: .white.opacity(0.6), size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Let Dr. Mac see everything")
                        .font(.display(18, relativeTo: .headline))
                        .textCase(.uppercase)
                    Text("macOS keeps some folders (Mail, Messages, Safari and others) closed to apps. Give Dr. Mac Full Disk Access in System Settings so scans can look inside them, then come back here.")
                        .font(.mono(10.5))
                        .opacity(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PillButton(title: "Open Settings", symbol: "arrow.up.right", circle: AppColors.butter) {
                    Permissions.openFullDiskAccessSettings()
                }
            }
            .foregroundStyle(AppColors.ink)
            .padding(16)
            .pastelCard(AppColors.lilac, radius: Radius.window)
        }
    }
}
