import FluffKit
import SwiftUI

/// One finding in the Clean up list: disclosure, checkbox, name, size, tier and the row menu.
/// Opened, it shows why it is listed, how it comes back and the exact paths or command.
struct CleanUpRow: View {
    let finding: Finding
    let home: URL
    @Binding var isSelected: Bool
    @Binding var isExpanded: Bool
    let onIgnore: () -> Void
    /// Opens the prepared prompt for an AI assistant. Nil hides the menu item.
    var onAskAssistant: (() -> Void)? = nil
    /// Why this finding cannot be cleaned right now, or nil.
    var blocker: String? = nil
    /// Whether the finding is ticked with some of its paths left out. The checkbox shows a dash.
    var isPartlySelected = false
    /// The checkbox of one path. Nil when the finding is cleaned as a whole.
    var pathSelection: ((Item) -> Binding<Bool>)? = nil

    /// Paths listed in an open row that is cleaned as a whole. The confirmation sheet always
    /// lists every one.
    private static let shownPathLimit = 40
    /// The same for a row whose paths can be ticked: a path that is not listed cannot be chosen.
    private static let pickablePathLimit = 1000

    /// Two sources that disagree make the checkbox show its mixed state.
    private var checkboxSources: [Binding<Bool>] {
        guard isPartlySelected else { return [$isSelected] }
        return [
            Binding(get: { true }, set: { isSelected = $0 }),
            Binding(get: { false }, set: { _ in }),
        ]
    }

    private var selectionValue: String {
        if blocker != nil { return "cannot be cleaned now" }
        if isPartlySelected { return "some paths selected" }
        return isSelected ? "selected" : "not selected"
    }

    private var title: String { CleanUpText.title(finding) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            if isExpanded {
                details
                    .padding(.leading, 42)
                    .padding(.bottom, 12)
            }
        }
        .contextMenu {
            if let onAskAssistant { Button("Ask an AI Assistant\u{2026}", action: onAskAssistant) }
            Button("Never suggest this", action: onIgnore)
        }
    }

    // MARK: Summary line

    private var summary: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                isExpanded.toggle()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isExpanded ? "Hide details of \(title)" : "Show details of \(title)")

            Toggle(sources: checkboxSources, isOn: \.self) { Text(title) }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("Select \(title)")
                .accessibilityValue(selectionValue)
                .disabled(blocker != nil)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(title)
                HStack(spacing: 8) {
                    if let blocker {
                        Label(blocker, systemImage: "pause.circle")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .help(blocker)
                    }
                    if finding.dataLoss != nil {
                        Label(CleanUpText.dataLossLabel, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                            .fixedSize()
                            .accessibilityLabel("Warning: \(CleanUpText.dataLossLabel)")
                    }
                    if let lastUsed = CleanUpText.lastUsed(finding.lastUsed) {
                        Text(lastUsed)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { isExpanded.toggle() }

            Text(ByteFormat.string(finding.bytes))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel("Size \(ByteFormat.string(finding.bytes))")

            TierBadge(tier: finding.rule.tier)
                .fixedSize()

            Menu {
                if let onAskAssistant { Button("Ask an AI Assistant\u{2026}", action: onAskAssistant) }
                Button("Never suggest this", action: onIgnore)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More actions for \(title)")
        }
        .padding(.vertical, 8)
    }

    // MARK: Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let dataLoss = finding.dataLoss {
                Label(dataLoss, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            detail("Why", finding.rule.why)
            detail("How it comes back", finding.rule.restore)
            removal
            if !finding.items.isEmpty {
                paths
            }
        }
        .font(.callout)
        .textSelection(.enabled)
    }

    private func detail(_ heading: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(heading)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var removal: some View {
        let remove = finding.rule.remove
        VStack(alignment: .leading, spacing: 2) {
            Text("How it is removed")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if remove.kind == .command, let command = remove.command {
                Text("Runs: \(command.joined(separator: " "))")
                    .font(.callout.monospaced())
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(command.joined(separator: " "))
                if let fallback = remove.fallback, !finding.items.isEmpty {
                    Text("If the tool is not installed, the paths below are handled instead. \(CleanUpText.methodDescription(fallback))")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(CleanUpText.methodDescription(remove.kind))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var paths: some View {
        let shown = finding.items.prefix(pathSelection == nil ? Self.shownPathLimit : Self.pickablePathLimit)
        let hidden = finding.items.count - shown.count
        return VStack(alignment: .leading, spacing: 3) {
            Text(finding.items.count == 1 ? "Path" : "Paths")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if pathSelection != nil {
                Text("Tick single paths to clean only those.")
                    .foregroundStyle(.secondary)
            }
            ForEach(shown) { item in
                let path = CleanUpText.displayPath(item.url, home: home)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if let pathSelection {
                        Toggle(isOn: pathSelection(item)) { Text(path) }
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                            .accessibilityLabel("Select \(path)")
                            .disabled(blocker != nil)
                    }
                    Text(path)
                        .font(.callout.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(ByteFormat.string(item.bytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                if let note = item.note {
                    Text(note)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if hidden > 0 {
                Text("And \(CleanUpText.count(hidden, "more path")). The confirmation sheet lists every one.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
