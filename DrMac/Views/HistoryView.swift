import SwiftUI

/// Past scans and everything they found
struct HistoryView: View {
    @Environment(AppState.self) private var state
    @State private var confirmClear = false

    var body: some View {
        let records = state.history.records
        Screen {
            ScreenHeader(title: "History", subtitle: "Every scan, and new files that turned out to be threats") {
                if !records.isEmpty {
                    GhostButton(title: "Clear", symbol: "xmark") { confirmClear = true }
                }
            }
            let waiting = state.history.needsAttention
            if !waiting.isEmpty {
                SectionLabel(text: "Waiting for you")
                BulkActions(detections: waiting)
                LazyVStack(spacing: 18) {
                    ForEach(waiting) { ThreatRow(detection: $0) }
                }
                SectionLabel(text: "All scans")
                    .padding(.top, 6)
            }
            if records.isEmpty {
                MessageCard(title: "No scans yet",
                            message: "Your scans show up here, along with anything they found and what happened to it.",
                            mood: .happy, fill: AppColors.lilac)
            } else {
                ForEach(records) { RecordRow(record: $0) }
            }
        }
        .confirmationDialog("Clear the history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) { state.history.clear() }
        } message: {
            Text("Anything in quarantine stays there.")
        }
    }
}

private struct RecordRow: View {
    let record: ScanRecord
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                if !record.threats.isEmpty { withAnimation(.snappy) { expanded.toggle() } }
            } label: {
                HStack(spacing: 12) {
                    SymbolTile(symbol: symbol, fill: tint, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.title)
                            .font(.mono(12, weight: .semibold))
                            .foregroundStyle(AppColors.text)
                        Text(detail)
                            .font(.mono(10))
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    Spacer()
                    if record.threats.isEmpty {
                        if record.scannerFailed == true {
                            TagPill(text: "Didn't finish", fill: AppColors.peach)
                        } else if record.checked == 0, !record.cancelled {
                            TagPill(text: "Nothing checked", fill: AppColors.butter)
                        } else {
                            TagPill(text: record.cancelled ? "Stopped" : "All clear", fill: record.cancelled ? AppColors.butter : AppColors.mint)
                        }
                    } else {
                        TagPill(text: "\(record.threats.count) found", fill: AppColors.peach)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppColors.secondaryText)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                LazyVStack(spacing: 10) {
                    ForEach(record.threats) { ThreatRow(detection: $0) }
                }
            }
        }
        .padding(14)
        .card(radius: Radius.row)
    }

    private var symbol: String {
        switch record.kind {
        case .quick: "magnifyingglass"
        case .full: "internaldrive.fill"
        case .custom: "doc.viewfinder.fill"
        case .watch: "eye.fill"
        }
    }

    private var tint: Color {
        switch record.kind {
        case .quick: AppColors.periwinkle
        case .full: AppColors.butter
        case .custom: AppColors.lilac
        case .watch: AppColors.mint
        }
    }

    private var detail: String {
        let when = record.finished.formatted(date: .abbreviated, time: .shortened)
        if record.kind == .watch { return "\(when) · as it arrived" }
        return "\(when) · \(Friendly.files(record.files)) · \(ScanningBlock.elapsed(from: record.started, to: record.finished))"
    }
}
