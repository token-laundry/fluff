import FluffKit
import SwiftUI

/// The outline half of Explore: the current folder's contents sorted by size, with folders
/// that open in place. Arrow keys move and open rows, Return or double click opens a folder,
/// Space shows Quick Look.
struct ExploreOutline: View {
    @Bindable var navigator: ExploreNavigator
    /// A narrow outline drops the bars, so names keep their room.
    var isCompact = false
    let onPrimaryAction: (SizeNode) -> Void
    let onQuickLook: () -> Void

    var body: some View {
        let total = navigator.current.bytes
        List(selection: $navigator.selectedID) {
            ForEach(navigator.rows) { row in
                ExploreOutlineRow(
                    row: row,
                    total: total,
                    isCompact: isCompact,
                    isExpanded: navigator.isExpanded(row.id),
                    canExpand: navigator.canOpen(row.node),
                    tier: navigator.finding(for: row.node)?.rule.tier,
                    toggle: { navigator.setExpanded(row.id, !navigator.isExpanded(row.id)) }
                )
                .tag(row.id)
            }
        }
        .contextMenu(forSelectionType: String.self) { _ in
        } primaryAction: { ids in
            guard let id = ids.first else { return }
            navigator.selectedID = id
            if let node = navigator.selectedNode { onPrimaryAction(node) }
        }
        .onKeyPress(.rightArrow) {
            guard let id = navigator.selectedID else { return .ignored }
            navigator.setExpanded(id, true)
            return .handled
        }
        .onKeyPress(.leftArrow) {
            navigator.collapseOrSelectParent()
            return .handled
        }
        .onKeyPress(.space) {
            onQuickLook()
            return .handled
        }
        .accessibilityLabel("Contents of \(navigator.current.url.lastPathComponent), largest first")
        .overlay {
            if navigator.rows.isEmpty {
                ContentUnavailableView("Nothing listed", systemImage: "folder", description: Text("This folder holds no items large enough to list."))
            }
        }
    }
}

private struct ExploreOutlineRow: View {
    let row: ExploreRow
    let total: Int64
    let isCompact: Bool
    let isExpanded: Bool
    let canExpand: Bool
    let tier: Tier?
    let toggle: () -> Void

    /// The rule match color when there is one, else the color of the row's top level item.
    private var swatch: Color {
        if let tier, tier != .manual { return tier.color }
        return ExplorePalette.color(row.colorIndex)
    }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if canExpand {
                    Button(action: toggle) {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 12)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Collapse" : "Expand")
                } else {
                    Color.clear.frame(width: 12)
                }
            }
            .padding(.leading, CGFloat(row.depth) * 14)

            RoundedRectangle(cornerRadius: 2)
                .fill(swatch.opacity(row.depth == 0 ? 0.75 : 0.35))
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Image(systemName: row.node.isDirectory ? "folder" : "doc")
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(row.node.url.lastPathComponent)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
                .help(row.node.url.lastPathComponent)
            Spacer(minLength: 6)
            if let tier, tier != .manual {
                TierBadge(tier: tier)
            }
            if !isCompact {
                SizeBar(value: row.node.bytes, total: total, tint: swatch, height: 5)
                    .frame(width: 48)
                    .accessibilityHidden(true)
            }
            ByteText(bytes: row.node.bytes)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: isCompact ? 0 : 64, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if canExpand {
                Button(isExpanded ? "Collapse" : "Expand", action: toggle)
            }
        }
    }
}
