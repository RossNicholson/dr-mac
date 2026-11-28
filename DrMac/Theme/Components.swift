import SwiftUI

// Dr. Mac's own pieces. The shared buttons, labels and cards come from the
// HouseStyle package.

/// The big status card: mascot, how the Mac is doing, and a line under it
struct HealthBlock: View {
    @Environment(AppState.self) private var state
    let health: Health
    var compact = false
    var action: (() -> Void)? = nil

    var body: some View {
        let content = HStack(spacing: compact ? 12 : 20) {
            if !compact {
                Mascot(mood: health.mood, size: 96, disc: .white.opacity(0.55))
            }
            VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                Text(health.title)
                    .font(.display(compact ? 19 : 32, relativeTo: .title))
                    .textCase(.uppercase)
                    .lineLimit(2)
                Text(detail)
                    .font(.mono(compact ? 10 : 11))
                    .opacity(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                if health == .gettingReady {
                    DefinitionsProgress()
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let action, compact, health != .gettingReady {
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(AppColors.ink, in: Circle())
                    .onTapGesture(perform: action)
            }
        }
        .foregroundStyle(AppColors.ink)
        .padding(compact ? 14 : 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pastelCard(health.tint, radius: compact ? Radius.block : Radius.hero)

        if let action, compact {
            Button(action: action) { content }.buttonStyle(PressableStyle())
        } else {
            content
        }
    }

    private var detail: String {
        switch health {
        case .gettingReady:
            if case .failed(let why) = state.definitions.lastOutcome { return why }
            if case .coolDown(let why) = state.definitions.lastOutcome { return why }
            return "Downloading virus definitions from ClamAV (about 110 MB). This only happens once."
        case .threats:
            return "Dr. Mac found something it couldn't deal with by itself. Have a look and choose what to do."
        case .outdated:
            return "Dr. Mac hasn't been able to check for new definitions for a few days, so new threats could slip past. Check your internet connection, then update."
        case .noScanYet:
            return compact ? "Run a quick scan to check your Mac." : "Everything's set up. Run a quick scan to check the places threats usually turn up."
        case .good:
            if let last = state.history.lastScan {
                return "Last \(last.kind == .custom ? "scan" : last.kind.title.lowercased()) \(Friendly.ago(last.finished).lowercased()). Nothing waiting for you."
            }
            return "Nothing waiting for you."
        }
    }
}

/// The first download of definitions, with a bar when freshclam reports progress
struct DefinitionsProgress: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let defs = state.definitions
        if defs.isUpdating {
            VStack(alignment: .leading, spacing: 4) {
                if let fraction = defs.progress {
                    MeterBar(fraction: fraction, fill: AppColors.ink, height: 6)
                        .frame(maxWidth: 300)
                } else {
                    ProgressView().progressViewStyle(.linear).tint(AppColors.ink).frame(maxWidth: 300)
                }
                if let name = defs.fetching {
                    Text("Fetching \(name) definitions…")
                        .font(.mono(9.5))
                        .opacity(0.7)
                }
            }
        } else if !defs.isReady {
            GhostButton(title: "Try again", symbol: "arrow.clockwise") { defs.update() }
        }
    }
}

/// A scan in progress: what it's doing, how far along, threats so far, Stop
struct ScanningBlock: View {
    @Environment(AppState.self) private var state
    var compact = false

    var body: some View {
        let scan = state.scan
        let p = scan.progress
        let starting: Bool = if case .starting = scan.phase { true } else { false }
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(spacing: compact ? 10 : 20) {
                if !compact {
                    Mascot(mood: .working, size: 92, disc: .white.opacity(0.55))
                }
                VStack(alignment: .leading, spacing: compact ? 4 : 8) {
                    Text(starting ? "Getting ready" : "\(scan.runningKind?.title ?? "Scanning")")
                        .font(.display(compact ? 19 : 30, relativeTo: .title))
                        .textCase(.uppercase)
                    Text(starting ? "Loading \(state.definitions.info.signatures.formatted()) virus signatures…"
                         : (p.current.isEmpty ? " " : Friendly.shortPath(p.current)))
                        .font(.mono(compact ? 9.5 : 11))
                        .opacity(0.75)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let fraction = scan.fraction {
                        MeterBar(fraction: fraction, fill: AppColors.ink, height: compact ? 6 : 8)
                            .frame(maxWidth: compact ? .infinity : 360)
                    } else {
                        ProgressView().progressViewStyle(.linear).tint(AppColors.ink)
                            .frame(maxWidth: compact ? .infinity : 360)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !compact {
                    GhostButton(title: "Stop", symbol: "stop.fill") { scan.cancel() }
                }
            }
            HStack(spacing: compact ? 10 : 18) {
                Stat(label: "Files", value: p.files.formatted(), compact: compact)
                if !compact { Stat(label: "Checked", value: Friendly.bytes(p.bytes), compact: compact) }
                Stat(label: "Threats", value: "\(p.threats.count)", compact: compact, alert: !p.threats.isEmpty)
                if let started = scan.started, !compact {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Stat(label: "Time", value: Self.elapsed(from: started, to: context.date), compact: compact)
                    }
                }
                Spacer(minLength: 0)
                if compact {
                    Button("Stop") { scan.cancel() }
                        .buttonStyle(.plain)
                        .font(.mono(10.5, weight: .semibold))
                        .underline()
                }
            }
            .padding(.leading, compact ? 0 : 112)
        }
        .foregroundStyle(AppColors.ink)
        .padding(compact ? 14 : 24)
        .pastelCard(AppColors.periwinkle, radius: compact ? Radius.block : Radius.hero)
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    private struct Stat: View {
        let label: String
        let value: String
        let compact: Bool
        var alert = false

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.mono(compact ? 8.5 : 9.5, weight: .semibold))
                    .textCase(.uppercase)
                    .opacity(0.65)
                Text(value)
                    .font(.display(compact ? 16 : 22, relativeTo: .headline))
                    .foregroundStyle(alert ? AppColors.destructive : AppColors.ink)
                    .monospacedDigit()
            }
        }
    }
}

/// A friendly message with the mascot, for empty and error states
struct MessageCard: View {
    let title: String
    let message: String
    var mood: Mascot.Mood = .happy
    var fill: Color = AppColors.mint

    var body: some View {
        HStack(spacing: 20) {
            Mascot(mood: mood, size: 84, disc: .white.opacity(0.55))
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.display(26, relativeTo: .title))
                    .textCase(.uppercase)
                Text(message)
                    .font(.mono(11))
                    .opacity(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(AppColors.ink)
        .padding(24)
        .pastelCard(fill, radius: Radius.hero)
    }
}

/// "Mark all as fine" and "Quarantine all" for a list of threats, shown when
/// two or more are waiting
struct BulkActions: View {
    @Environment(AppState.self) private var state
    let detections: [Detection]
    @State private var confirmAllow = false
    @State private var confirmQuarantine = false

    var body: some View {
        let waiting = detections.filter(\.needsAttention)
        if waiting.count > 1 {
            let unwanted = waiting.filter(\.isUnwanted).count
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("\(waiting.count) waiting for you")
                        .font(.mono(11, weight: .semibold))
                        .foregroundStyle(AppColors.text)
                    Spacer()
                    if state.bulkBusy {
                        ProgressView().controlSize(.small)
                        Text("Working…")
                            .font(.mono(10.5))
                            .foregroundStyle(AppColors.secondaryText)
                    } else {
                        GhostButton(title: "Mark all as fine", symbol: "checkmark.seal") { confirmAllow = true }
                        PillButton(title: "Quarantine all", symbol: "cross.case.fill", circle: AppColors.peach) {
                            confirmQuarantine = true
                        }
                    }
                }
                if unwanted > 0 {
                    Text(unwanted == waiting.count
                         ? "These are all unwanted-app matches. They're often false alarms on developer tools, game files and browser caches: check a few before you decide."
                         : unwanted == 1
                         ? "1 of these is an unwanted-app match. Those are often false alarms on developer tools, game files and browser caches."
                         : "\(unwanted) of these are unwanted-app matches, which are often false alarms on developer tools, game files and browser caches.")
                        .font(.mono(10))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .card(radius: Radius.row)
            .confirmationDialog("Mark \(waiting.count) files as fine?", isPresented: $confirmAllow) {
                Button("Mark all as fine") { Task { await state.allowAll(waiting) } }
            } message: {
                Text("They stay where they are and won't be flagged again. Only do this if you know they're safe. You can undo it for any file under Settings › Trusted files.")
            }
            .confirmationDialog("Quarantine \(waiting.count) files?", isPresented: $confirmQuarantine) {
                Button("Quarantine all", role: .destructive) { Task { await state.quarantineAll(waiting) } }
            } message: {
                Text("They're moved somewhere they can't run. Apps they belong to may stop working until you put them back.")
            }
        }
    }
}

/// One threat in a list, with what can be done about it
struct ThreatRow: View {
    @Environment(AppState.self) private var state
    let detection: Detection
    /// Still scanning: threats are dealt with together when the scan ends
    var pending = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SymbolTile(symbol: icon, fill: tint, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(detection.name)
                    .font(.mono(12, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(Friendly.shortPath((detection.path as NSString).deletingLastPathComponent))
                    .font(.mono(10))
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    TagPill(text: Friendly.kind(detection.signature), fill: AppColors.peach)
                    if let platform = Friendly.platform(detection.signature) {
                        TagPill(text: platform, fill: AppColors.lilac)
                    }
                    Text(detection.signature)
                        .font(.mono(9.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if pending {
                TagPill(text: state.settings.autoQuarantine && !detection.isUnwanted ? "Dealt with at the end" : "Decide at the end",
                        fill: AppColors.butter)
            } else {
                actions
                    .disabled(state.bulkBusy)
            }
        }
        .padding(14)
        .card(radius: Radius.row)
    }

    private var icon: String {
        switch detection.action {
        case .found, .couldNotMove: "exclamationmark.triangle.fill"
        case .quarantined: "cross.case.fill"
        case .allowed, .restored: "checkmark.seal.fill"
        case .deleted, .gone: "trash.fill"
        }
    }

    private var tint: Color {
        detection.needsAttention ? AppColors.peach : AppColors.mint
    }

    @ViewBuilder private var actions: some View {
        switch detection.action {
        case .found, .couldNotMove:
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 8) {
                    Button("Show in Finder") {
                        NSWorkspace.shared.selectFile(detection.path, inFileViewerRootedAtPath: "")
                    }
                    .buttonStyle(.plain)
                    .font(.mono(10, weight: .medium))
                    .underline()
                    .foregroundStyle(AppColors.secondaryText)
                    Button("It's fine") { state.allow(detection) }
                        .buttonStyle(.plain)
                        .font(.mono(10, weight: .medium))
                        .underline()
                        .foregroundStyle(AppColors.secondaryText)
                        .help("Leave it where it is and don't flag this file again")
                    PillButton(title: "Quarantine", symbol: "cross.case.fill", circle: AppColors.peach) {
                        state.quarantine(detection)
                    }
                }
                .fixedSize()
                if case .couldNotMove(let why) = detection.action {
                    Text(why)
                        .font(.mono(9.5))
                        .foregroundStyle(AppColors.destructive)
                        .frame(maxWidth: 360, alignment: .trailing)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .quarantined:
            TagPill(text: "In quarantine", fill: AppColors.mint)
        case .allowed:
            TagPill(text: "Marked as fine", fill: AppColors.butter)
        case .restored:
            TagPill(text: "Put back", fill: AppColors.butter)
        case .deleted:
            TagPill(text: "Deleted", fill: AppColors.surfaceHover, foreground: AppColors.text)
        case .gone:
            TagPill(text: "No longer there", fill: AppColors.surfaceHover, foreground: AppColors.text)
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
