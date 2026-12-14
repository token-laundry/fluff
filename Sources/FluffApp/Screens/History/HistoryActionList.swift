import FluffKit
import SwiftUI

/// The action log, grouped by day, newest first.
struct HistoryActionList: View {
    let groups: [HistoryActionGroup]
    let failures: [UUID: String]
    let restoringID: UUID?
    let askRestore: (HistoryActionRow) -> Void

    /// Whether any row can be put back, so the others reserve the room of the button.
    private var hasRestorable: Bool {
        groups.contains { $0.rows.contains(where: \.canRestore) }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.title)
                            .font(.subheadline.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 12)
                        if let summary = group.summary {
                            Text(summary)
                                .font(.callout)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    VStack(spacing: 0) {
                        ForEach(group.rows) { row in
                            if row.id != group.rows.first?.id {
                                Divider().padding(.leading, 44).padding(.trailing, 12)
                            }
                            HistoryActionRowView(
                                row: row,
                                failure: failures[row.id],
                                isRestoring: restoringID == row.id,
                                restoreDisabled: restoringID != nil,
                                reservesRestoreColumn: hasRestorable,
                                askRestore: { askRestore(row) }
                            )
                        }
                    }
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }
}

/// One line of the action log.
struct HistoryActionRowView: View {
    let row: HistoryActionRow
    let failure: String?
    let isRestoring: Bool
    let restoreDisabled: Bool
    /// True when some row of the list has a Put Back button. Rows without one keep the same
    /// room free, so the sizes of all rows line up in one column.
    var reservesRestoreColumn = false
    let askRestore: () -> Void

    /// Wide enough for the longest size `ByteFormat` writes, such as "999 bytes".
    private static let sizeColumnWidth: CGFloat = 76

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(symbolColor)
                    .frame(width: 20)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(row.entry.time.formatted(date: .omitted, time: .shortened))
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    if !row.target.isEmpty {
                        Text(row.target)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(row.target)
                    }
                    Text(statusLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Every row shows a size. For a failed or refused action it is the size that
                // was not removed, struck through.
                ByteText(bytes: row.bytes)
                    .strikethrough(row.entry.result != .done)
                    .foregroundStyle(row.countsAsCleaned ? .primary : .secondary)
                    .lineLimit(1)
                    .frame(width: Self.sizeColumnWidth, alignment: .trailing)
                    .help(row.entry.result == .done ? "" : "Not removed")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)

            if row.canRestore {
                restoreControl
            } else if reservesRestoreColumn {
                Button("Put Back") {}
                    .fixedSize()
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var restoreControl: some View {
        if isRestoring {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Putting \(row.title) back")
        } else {
            Button("Put Back", action: askRestore)
                .disabled(restoreDisabled)
                .fixedSize()
                .help("Move it from the Trash back to \(row.target)")
                .accessibilityLabel("Put back \(row.title)")
                .accessibilityHint("Asks first, then moves it from the Trash back to \(row.target)")
        }
    }

    private var statusLine: String {
        var parts = [HistoryActions.statusText(row)]
        if let note = HistoryActions.restoreNote(row) { parts.append(note) }
        var line = parts.joined(separator: ". ")
        if let problem = HistoryActions.problemText(row) { line += ": \(problem)" }
        return line
    }

    private var accessibilityLabel: String {
        var label = HistoryActions.accessibilityLabel(row)
        label += ", " + row.entry.time.formatted(date: .omitted, time: .shortened)
        if let failure { label += ". " + failure }
        return label
    }

    private var symbol: String {
        switch row.entry.result {
        case .failed: return "exclamationmark.triangle"
        case .refused: return "hand.raised"
        case .done, .planned:
            switch row.kind {
            case .trashed: return "trash"
            case .deleted: return "xmark.bin"
            case .command: return "terminal"
            case .restored: return "arrow.uturn.backward"
            }
        }
    }

    private var symbolColor: Color {
        switch row.entry.result {
        case .failed: .orange
        case .refused: .secondary
        case .done, .planned: row.kind == .restored ? .green : .secondary
        }
    }
}
