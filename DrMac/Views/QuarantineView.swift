import SwiftUI

/// Files Dr. Mac moved out of harm's way: put them back or delete them
struct QuarantineView: View {
    @Environment(AppState.self) private var state
    @State private var confirmDeleteAll = false

    var body: some View {
        let items = state.quarantine.items
        Screen {
            ScreenHeader(title: "Quarantine", subtitle: subtitle(items)) {
                if !items.isEmpty {
                    GhostButton(title: "Delete all", symbol: "trash") { confirmDeleteAll = true }
                }
            }
            if let error = state.quarantine.error {
                SettingNote(error)
            }
            if items.isEmpty {
                MessageCard(title: "Nothing in quarantine",
                            message: "When Dr. Mac finds a threat it moves it here, where it can't run or be opened. You can put it back if it was a mistake, or delete it for good.",
                            mood: .happy, fill: AppColors.mint)
            } else {
                Text("Files here are locked away: they can't run or be opened. Put one back only if you're sure it's safe.")
                    .font(.mono(10.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(items) { QuarantineRow(item: $0) }
            }
        }
        .confirmationDialog("Delete everything in quarantine?", isPresented: $confirmDeleteAll) {
            Button("Delete \(items.count) file\(items.count == 1 ? "" : "s")", role: .destructive) {
                state.deleteAllQuarantined()
            }
        } message: {
            Text("They'll be gone for good. This can't be undone.")
        }
    }

    private func subtitle(_ items: [QuarantineItem]) -> String {
        items.isEmpty ? "Threats Dr. Mac has locked away"
            : "\(items.count) file\(items.count == 1 ? "" : "s") locked away · \(Friendly.bytes(state.quarantine.totalSize))"
    }
}

private struct QuarantineRow: View {
    @Environment(AppState.self) private var state
    let item: QuarantineItem
    @State private var confirmRestore = false
    @State private var confirmDelete = false

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: "cross.case.fill", fill: AppColors.peach, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.mono(12, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("From \(Friendly.shortPath((item.originalPath as NSString).deletingLastPathComponent)) · \(item.date.formatted(date: .abbreviated, time: .shortened)) · \(Friendly.bytes(item.size))")
                    .font(.mono(10))
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    TagPill(text: Friendly.kind(item.signature), fill: AppColors.peach)
                    if let platform = Friendly.platform(item.signature) {
                        TagPill(text: platform, fill: AppColors.lilac)
                    }
                    Text(item.signature)
                        .font(.mono(9.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Put back") { confirmRestore = true }
                .buttonStyle(.plain)
                .font(.mono(10, weight: .medium))
                .underline()
                .foregroundStyle(AppColors.secondaryText)
            GhostButton(title: "Delete", symbol: "trash") { confirmDelete = true }
        }
        .padding(14)
        .card(radius: Radius.row)
        .confirmationDialog("Put \(item.name) back?", isPresented: $confirmRestore) {
            Button("Put back and trust it") { state.restore(item, trust: true) }
            Button("Put back only") { state.restore(item, trust: false) }
        } message: {
            Text("It goes back to \(Friendly.shortPath((item.originalPath as NSString).deletingLastPathComponent)). Only do this if you're sure it's safe. \"Trust it\" means Dr. Mac won't flag this file again.")
        }
        .confirmationDialog("Delete \(item.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { state.delete(item) }
        } message: {
            Text("It'll be gone for good. This can't be undone.")
        }
    }
}
