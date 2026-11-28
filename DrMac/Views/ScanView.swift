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
                DriveOffers()
                QueuedCard()
                FullDiskAccessBanner()
                if !state.definitions.isReady {
                    HealthBlock(health: .gettingReady)
                }
                ScanChoices()
                DropZone()
                TestCard()
            case .starting, .scanning:
                ScanningBlock()
                if !state.queuedPaths.isEmpty {
                    let n = state.queuedPaths.count
                    Text("Next: \(n == 1 ? (state.queuedPaths[0] as NSString).lastPathComponent : "\(n) items"), as soon as this scan ends.")
                        .font(.mono(10.5))
                        .foregroundStyle(AppColors.secondaryText)
                }
                if !state.scan.progress.threats.isEmpty {
                    SectionLabel(text: "Found so far")
                    LazyVStack(spacing: 18) {
                        ForEach(state.scan.progress.threats) { ThreatRow(detection: $0, pending: true) }
                    }
                }
            case .finished(let record):
                ResultCard(record: record)
                QueuedCard()
                DriveOffers()
                if !record.threats.isEmpty {
                    SectionLabel(text: record.threats.count == 1 ? "What it found" : "What it found (\(record.threats.count))")
                        .padding(.top, 4)
                    BulkActions(detections: record.threats)
                    LazyVStack(spacing: 18) {
                        ForEach(record.threats) { ThreatRow(detection: $0) }
                    }
                    WindowsNote(threats: record.threats)
                }
                if record.denied > 0 || (record.privateFiles ?? 0) > 0 {
                    FullDiskAccessBanner()
                }
            case .failed(let why):
                MessageCard(title: "The scan couldn't start", message: why, mood: .worried, fill: AppColors.peach)
                GhostButton(title: "Back", symbol: "arrow.left") { state.scan.dismiss() }
                QueuedCard()
            }
        }
    }
}

/// The summary at the end of a scan
private struct ResultCard: View {
    let record: ScanRecord

    var body: some View {
        let clean = record.threats.isEmpty && record.scannerFailed != true && (record.checked > 0 || record.files == 0)
        let fill = record.scannerFailed == true ? AppColors.peach
            : clean ? AppColors.mint : (record.threats.contains(where: \.needsAttention) ? AppColors.peach : AppColors.butter)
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
                    TagPill(text: "\(record.files.formatted()) file\(record.files == 1 ? "" : "s")", fill: .white.opacity(0.7))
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
        if record.files == 0, record.threats.isEmpty, !record.cancelled { return "Nothing to check" }
        if record.files > 0, record.checked == 0, record.threats.isEmpty, record.scannerFailed != true, !record.cancelled {
            return "Couldn't check \(record.files == 1 ? "it" : "them")"
        }
        if record.scannerFailed == true { return record.threats.isEmpty ? "Scan didn't finish" : "Didn't finish: \(count) found" }
        if record.cancelled { return record.threats.isEmpty ? "Scan stopped" : "Stopped: \(count) found" }
        return record.threats.isEmpty ? "All clear" : "\(count) found"
    }

    private var count: String {
        record.threats.count == 1 ? "1 threat" : "\(record.threats.count) threats"
    }

    private var detail: String {
        var parts: [String] = []
        if record.scannerFailed == true {
            parts.append("The scanner stopped working after \(Friendly.files(record.files)), so the rest weren't checked. Try the scan again.")
        }
        if record.files == 0, record.threats.isEmpty, !record.cancelled {
            parts.append("Dr. Mac didn't find any files it could check there (empty, excluded, or only in iCloud).")
        } else if record.threats.isEmpty {
            if record.scannerFailed == true {
                // said above
            } else if record.cancelled {
                parts.append("Nothing found in the files checked before you stopped it.")
            } else if record.checked == 0 {
                // the reasons follow
            } else if record.incomplete {
                parts.append("Nothing harmful in the files Dr. Mac could check.")
            } else {
                parts.append("Dr. Mac checked every file and found nothing harmful.")
            }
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
        // Privacy blocks (Safari, Mail, Messages data without Full Disk
        // Access) are recorded apart from real read errors
        let privateFiles = record.privateFiles ?? 0
        let closed = [Self.plural(record.denied, "folder"), Self.plural(privateFiles, "file")].compactMap { $0 }
        if !closed.isEmpty { parts.append("macOS kept \(closed.joined(separator: " and ")) private.") }
        if let files = Self.plural(record.errors, "file") { parts.append("\(files) couldn't be read.") }
        if let files = Self.plural(record.tooBig ?? 0, "file") {
            parts.append("\(files) \((record.tooBig ?? 0) == 1 ? "was" : "were") too big to check fully (see the size limit in Settings).")
        }
        return parts.joined(separator: " ")
    }

    /// "3 files", or nil for none
    private static func plural(_ n: Int, _ noun: String) -> String? {
        n > 0 ? "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")" : nil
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

/// Drives plugged in that Dr. Mac offered to check
private struct DriveOffers: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ForEach(state.offeredDrives) { drive in
            HStack(spacing: 14) {
                SymbolTile(symbol: "externaldrive.fill", fill: AppColors.periwinkle, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(drive.name) is connected")
                        .font(.mono(12, weight: .semibold))
                        .foregroundStyle(AppColors.text)
                        .lineLimit(1)
                    Text("Check everything on it for threats? Big drives can take a while.")
                        .font(.mono(10.5))
                        .foregroundStyle(AppColors.secondaryText)
                }
                Spacer()
                Menu {
                    Button("Not now") { state.dismissDrive(id: drive.id) }
                    Button("Don't ask for this drive") { state.ignoreDrive(id: drive.id) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(AppColors.secondaryText)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Not now, or don't ask for this drive again")
                GhostButton(title: "Scan", symbol: "play.fill") { state.scanDrive(id: drive.id) }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: Radius.window)
                    .strokeBorder(AppColors.hairline, lineWidth: 2)
            }
        }
    }
}

/// Files sent during a scan that are still waiting (the scan was stopped,
/// couldn't start, or left threats to decide on first)
private struct QueuedCard: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if !state.queuedPaths.isEmpty, !state.scan.isRunning {
            let n = state.queuedPaths.count
            HStack(spacing: 14) {
                Image(systemName: "tray.full")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppColors.secondaryText)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Still to check: \(n == 1 ? (state.queuedPaths[0] as NSString).lastPathComponent : "\(n) items")")
                        .font(.mono(12, weight: .semibold))
                        .foregroundStyle(AppColors.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Sent to Dr. Mac while another scan was running.")
                        .font(.mono(10.5))
                        .foregroundStyle(AppColors.secondaryText)
                }
                Spacer()
                GhostButton(title: "Forget", symbol: "xmark") {
                    state.queuedPaths = []
                    state.queuedAfter = nil
                }
                GhostButton(title: "Scan now", symbol: "play.fill") { state.scanQueued() }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: Radius.window)
                    .strokeBorder(AppColors.hairline, lineWidth: 2)
            }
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
