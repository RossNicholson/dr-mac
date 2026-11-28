import SwiftUI

/// Start a scan, watch it run, and see what it found
struct ScanView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Screen {
            ScreenHeader(title: "Scan", subtitle: "Check your Mac, or just the files you choose") {
                if case .finished = state.scan.phase {
                    GhostButton(title: "New scan", symbol: "arrow.counterclockwise") { state.scan.dismiss() }
                }
            }
            switch state.scan.phase {
            case .idle:
                FullDiskAccessBanner()
                if !state.definitions.isReady {
                    HealthBlock(health: .gettingReady)
                }
                ScanChoices()
                DropZone()
                TestCard()
            case .starting, .scanning:
                ScanningBlock()
                if !state.scan.progress.threats.isEmpty {
                    SectionLabel(text: "Found so far")
                    ForEach(state.scan.progress.threats) { ThreatRow(detection: $0, pending: true) }
                }
            case .finished(let record):
                ResultCard(record: record)
                if !record.threats.isEmpty {
                    SectionLabel(text: record.threats.count == 1 ? "What it found" : "What it found (\(record.threats.count))")
                        .padding(.top, 4)
                    ForEach(record.threats) { ThreatRow(detection: $0) }
                    WindowsNote(threats: record.threats)
                }
                if record.denied > 0 || record.errors > 0, !state.hasFullDiskAccess {
                    FullDiskAccessBanner()
                }
            case .failed(let why):
                MessageCard(title: "The scan couldn't start", message: why, mood: .worried, fill: AppColors.peach)
                GhostButton(title: "Back", symbol: "arrow.left") { state.scan.dismiss() }
            }
        }
    }
}

/// The summary at the end of a scan
private struct ResultCard: View {
    @Environment(AppState.self) private var state
    let record: ScanRecord

    var body: some View {
        let clean = record.threats.isEmpty
        let fill = clean ? AppColors.mint : (record.threats.contains(where: \.needsAttention) ? AppColors.peach : AppColors.butter)
        HStack(spacing: 20) {
            Mascot(mood: clean ? .proud : .worried, size: 96, disc: .white.opacity(0.55))
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.display(32, relativeTo: .title))
                    .textCase(.uppercase)
                Text(detail)
                    .font(.mono(11))
                    .opacity(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    TagPill(text: "\(record.files.formatted()) files", fill: .white.opacity(0.7))
                    TagPill(text: Friendly.bytes(record.bytes), fill: .white.opacity(0.7))
                    TagPill(text: ScanningBlock.elapsed(from: record.started, to: record.finished), fill: .white.opacity(0.7))
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(AppColors.ink)
        .padding(24)
        .pastelCard(fill, radius: Radius.hero)
    }

    private var title: String {
        if record.cancelled { return record.threats.isEmpty ? "Scan stopped" : "Stopped: \(count) found" }
        return record.threats.isEmpty ? "All clear" : "\(count) found"
    }

    private var count: String {
        record.threats.count == 1 ? "1 threat" : "\(record.threats.count) threats"
    }

    private var detail: String {
        var parts: [String] = []
        if record.threats.isEmpty {
            parts.append(record.cancelled ? "Nothing found in the files checked before you stopped it." : "Dr. Mac checked every file and found nothing harmful.")
        } else {
            let moved = record.threats.filter { if case .quarantined = $0.action { true } else { false } }.count
            if moved == record.threats.count {
                parts.append(moved == 1 ? "It's been moved to quarantine, where it can't do any harm." : "They've all been moved to quarantine, where they can't do any harm.")
            } else if moved > 0 {
                parts.append("\(moved) moved to quarantine. The rest need you: see below.")
            } else {
                parts.append("Choose what to do with \(record.threats.count == 1 ? "it" : "each one") below.")
            }
        }
        // Without Full Disk Access, unreadable files are almost all macOS
        // privacy protection (Safari, Mail, Messages data), not faults
        let files = "\(record.errors.formatted()) file\(record.errors == 1 ? "" : "s")"
        let folders = "\(record.denied.formatted()) folder\(record.denied == 1 ? "" : "s")"
        if !state.hasFullDiskAccess, record.errors > 0 || record.denied > 0 {
            let closed = [record.denied > 0 ? folders : nil, record.errors > 0 ? files : nil].compactMap { $0 }
            parts.append("macOS kept \(closed.joined(separator: " and ")) private.")
        } else {
            if record.errors > 0 { parts.append("\(files) couldn't be read.") }
            if record.denied > 0 { parts.append("macOS kept \(folders) closed.") }
        }
        return parts.joined(separator: " ")
    }
}

/// Most of what ClamAV catches is Windows malware. Say what that means.
private struct WindowsNote: View {
    let threats: [Detection]

    var body: some View {
        if threats.allSatisfy({ Friendly.platform($0.signature) == "Windows" }) {
            Text("These are Windows threats: they can't run on a Mac, but they could harm a Windows PC if you pass them on. Quarantining them is still the safe choice.")
                .font(.mono(10.5))
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}

/// Drop files here to scan them
private struct DropZone: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(AppColors.secondaryText)
            VStack(alignment: .leading, spacing: 3) {
                Text("Drop files or folders here")
                    .font(.mono(12, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                Text("Or drop them on Dr. Mac's Dock icon, or right-click in Finder and choose Services > Scan with Dr. Mac.")
                    .font(.mono(10.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: Radius.window)
                .strokeBorder(AppColors.hairline, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
        }
    }
}

/// Proves detection works with the harmless EICAR test file
private struct TestCard: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 14) {
            SymbolTile(symbol: "testtube.2", fill: AppColors.butter, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text("Test Dr. Mac")
                    .font(.mono(12, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                Text("Makes the EICAR test file, a harmless file every antivirus treats as a threat, and scans it so you can see Dr. Mac catch it.")
                    .font(.mono(10.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GhostButton(title: "Run test", symbol: "play.fill") { state.runTest() }
                .disabled(!state.definitions.isReady || state.scan.isRunning)
        }
        .padding(16)
        .card(radius: Radius.window)
    }
}
