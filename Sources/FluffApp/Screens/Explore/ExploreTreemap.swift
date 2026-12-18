import FluffKit
import SwiftUI
import os

/// The treemap half of Explore, drawn with `Canvas`. Click selects, double click opens a folder.
struct ExploreTreemap: View {
    let navigator: ExploreNavigator
    let onPrimaryAction: (SizeNode) -> Void

    private static let log = Logger(subsystem: "dev.tokenlaundry.fluff", category: "explore")
    /// The tile under the pointer. It is lifted a little so it is clear what a click would pick.
    @State private var hoveredID: String?

    /// - Parameter hovering: A tile to show as hovered from the start, for previews.
    init(navigator: ExploreNavigator, hovering: String? = nil, onPrimaryAction: @escaping (SizeNode) -> Void) {
        self.navigator = navigator
        self.onPrimaryAction = onPrimaryAction
        _hoveredID = State(initialValue: hovering)
    }

    var body: some View {
        GeometryReader { proxy in
            let tiles = navigator.tiles(in: proxy.size)
            let selectedID = navigator.selectedID
            Canvas(rendersAsynchronously: false) { context, _ in
                let start = ContinuousClock.now
                Self.draw(tiles, selectedID: selectedID, hoveredID: hoveredID, in: &context)
                let elapsed = ContinuousClock.now - start
                Self.log.debug("draw: \(tiles.count) tiles in \(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000) ms")
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hoveredID = ExploreTileBuilder.hit(tiles, at: point)?.id
                case .ended: hoveredID = nil
                }
            }
            .gesture(
                SpatialTapGesture(count: 2)
                    .onEnded { value in
                        guard let tile = ExploreTileBuilder.hit(tiles, at: value.location) else { return }
                        navigator.select(tile)
                        if let node = tile.node { onPrimaryAction(node) }
                    }
                    .exclusively(
                        before: SpatialTapGesture()
                            .onEnded { value in
                                if let tile = ExploreTileBuilder.hit(tiles, at: value.location) {
                                    navigator.select(tile)
                                } else {
                                    navigator.selectedID = nil
                                }
                            })
            )
            .overlay(alignment: .topLeading) {
                if let tile = tiles.last(where: { $0.id == hoveredID }) {
                    hoverCard(for: tile, in: proxy.size)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Treemap of \(navigator.current.url.lastPathComponent)")
            .accessibilityChildren {
                ForEach(tiles) { tile in
                    Rectangle()
                        .frame(width: tile.rect.width, height: tile.rect.height)
                        .position(x: tile.rect.midX, y: tile.rect.midY)
                        .accessibilityLabel(Self.accessibilityLabel(for: tile))
                        .accessibilityAddTraits(tile.id == selectedID ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { navigator.select(tile) }
                }
            }
        }
        .frame(minWidth: 240, minHeight: 200)
    }

    // MARK: Hover card

    private static let cardWidth: CGFloat = 260
    private static let cardHeight: CGFloat = 58

    /// Full name, size and share of the tile under the pointer: small tiles have no label.
    /// It hangs below the tile, or above it when there is no room, and follows the tile, not
    /// the pointer, so moving inside a tile redraws nothing.
    private func hoverCard(for tile: ExploreTile, in size: CGSize) -> some View {
        let x = max(4, min(tile.rect.minX + 4, size.width - Self.cardWidth - 4))
        let below = tile.rect.maxY + 4
        let above = tile.rect.minY - Self.cardHeight - 4
        let y = below + Self.cardHeight <= size.height ? below : (above >= 0 ? above : max(4, size.height - Self.cardHeight - 4))
        return VStack(alignment: .leading, spacing: 2) {
            Text(tile.name)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(Self.detail(for: tile, of: navigator.current))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: Self.cardWidth, alignment: .leading)
        .fixedSize()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.quaternary))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .offset(x: x, y: y)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// "12.3 GB, 8% of Projects", with the tier when a rule matches the tile.
    static func detail(for tile: ExploreTile, of folder: SizeNode) -> String {
        var parts = [ByteFormat.string(tile.bytes)]
        if folder.bytes > 0 {
            let share = Double(tile.bytes) / Double(folder.bytes) * 100
            parts.append("\(share < 1 ? "under 1" : String(Int(share.rounded())))% of \(folder.url.lastPathComponent)")
        }
        if let tier = tile.tier, tier != .manual { parts.append("\(tier.title) rule match") }
        return parts.joined(separator: ", ")
    }

    // MARK: Drawing

    /// Corner radius of a top level tile, and of the tiles inside it.
    static let groupRadius: CGFloat = 7
    static let tileRadius: CGFloat = 4

    /// The base color of a tile: its rule tier, or the color of its top level folder.
    static func baseColor(for tile: ExploreTile) -> Color {
        switch tile.tier {
        case .safe: Tier.safe.color
        case .review: Tier.review.color
        case .manual, nil: tile.colorIndex.map(ExplorePalette.color) ?? .gray
        }
    }

    /// How strong a tile's color is. A folder that shows its children is a faint frame around
    /// them. Among siblings the largest is the strongest and each next one a step lighter, so
    /// a folder reads as separate items instead of one slab.
    static func strength(for tile: ExploreTile, rank: Int) -> Double {
        if case .other = tile.content { return 0.16 }
        if tile.headerRect != nil { return 0.16 }
        let matched = tile.tier == .safe || tile.tier == .review
        let top = matched ? 0.78 : 0.66
        return max(0.34, top - Double(rank) * 0.06)
    }

    static func fill(for tile: ExploreTile) -> Color {
        baseColor(for: tile).opacity(strength(for: tile, rank: 0))
    }

    private static func draw(
        _ tiles: [ExploreTile], selectedID: String?, hoveredID: String?, in context: inout GraphicsContext
    ) {
        var selected: Path?
        var ranks: [String: Int] = [:]

        for tile in tiles {
            let isGroup = tile.headerRect != nil
            // Gaps instead of lines: each tile gives up a little room on every side.
            let rect = tile.rect.insetBy(dx: tile.level == 1 ? 1.5 : 1, dy: tile.level == 1 ? 1.5 : 1)
            guard rect.width > 1, rect.height > 1 else { continue }
            let radius = min(isGroup || tile.level == 1 ? groupRadius : tileRadius, min(rect.width, rect.height) / 3)
            let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)

            let rankKey = "\(tile.level)-\(tile.colorIndex ?? -1)"
            let rank = isGroup ? 0 : ranks[rankKey, default: 0]
            if !isGroup, tile.node != nil { ranks[rankKey] = rank + 1 }

            let color = baseColor(for: tile)
            let strength = strength(for: tile, rank: rank)
            if isGroup {
                context.fill(shape, with: .color(color.opacity(strength)))
            } else {
                // Lighter at the top, so a tile reads as a surface and not as a flat block.
                context.fill(
                    shape,
                    with: .linearGradient(
                        Gradient(colors: [color.opacity(min(1, strength + 0.12)), color.opacity(strength)]),
                        startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
            }
            if tile.id == hoveredID, tile.id != selectedID {
                context.fill(shape, with: .color(.white.opacity(isGroup ? 0.06 : 0.14)))
                context.stroke(shape, with: .color(.primary.opacity(0.35)), lineWidth: 1)
            }
            if tile.id == selectedID { selected = shape }

            // Folders with children inside label their header strip; other tiles label their top.
            let labelRect = (tile.headerRect ?? rect).insetBy(dx: 6, dy: isGroup ? 1 : 4)
            guard labelRect.width >= 28, labelRect.height >= 11 else { continue }
            if tile.level == 2, rect.height < 18 { continue }
            drawLabel(for: tile, in: labelRect, context: &context)
        }

        if let selected {
            context.stroke(selected, with: .color(.accentColor), lineWidth: 3)
        }
    }

    /// A label is drawn only whole or cut at a character with an ellipsis, never through a glyph.
    /// The size goes first when name and size do not both fit, then the name is shortened, and
    /// a tile with room for fewer than `minimumLabelCharacters` gets no label.
    private static func drawLabel(for tile: ExploreTile, in rect: CGRect, context: inout GraphicsContext) {
        let font: Font = tile.level == 1 ? .caption.weight(.semibold) : .caption2
        func name(_ string: String) -> Text { Text(string).font(font).foregroundStyle(.primary) }
        let size = Text("  " + ByteFormat.string(tile.bytes)).font(font).foregroundStyle(.secondary)
        func fits(_ text: Text) -> GraphicsContext.ResolvedText? {
            let resolved = context.resolve(text)
            let measured = resolved.measure(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: rect.height))
            return measured.width <= rect.width && measured.height <= rect.height + 2 ? resolved : nil
        }

        // A roomy tile without children: the name, and the size on a line of its own.
        if tile.headerRect == nil, rect.height >= 34, rect.width >= 48, let title = fits(name(tile.name)) {
            context.draw(title, at: CGPoint(x: rect.minX, y: rect.minY), anchor: .topLeading)
            let line = title.measure(in: rect.size).height
            let sizeText = context.resolve(Text(ByteFormat.string(tile.bytes)).font(.caption2).foregroundStyle(.secondary))
            if sizeText.measure(in: rect.size).width <= rect.width {
                context.draw(sizeText, at: CGPoint(x: rect.minX, y: rect.minY + line + 1), anchor: .topLeading)
            }
            return
        }

        var label: GraphicsContext.ResolvedText?
        if rect.width >= 110 { label = fits(name(tile.name) + size) }
        if label == nil { label = fits(name(tile.name)) }
        if label == nil {
            var count = tile.name.count - 1
            // Each step drops a quarter of what is left, so a long name takes a few tries.
            while label == nil, count >= minimumLabelCharacters {
                label = fits(name(String(tile.name.prefix(count)) + "\u{2026}"))
                count = min(count - 1, count * 3 / 4)
            }
        }
        guard let label else { return }
        context.draw(label, at: CGPoint(x: rect.minX, y: rect.minY), anchor: .topLeading)
    }

    /// Fewest characters of a name worth showing before the ellipsis.
    static let minimumLabelCharacters = 3

    private static func accessibilityLabel(for tile: ExploreTile) -> String {
        var parts = [tile.name, ByteFormat.string(tile.bytes)]
        if let tier = tile.tier, tier != .manual { parts.append("\(tier.title) rule match") }
        if tile.level == 2, let node = tile.node {
            parts.append("in \(node.url.deletingLastPathComponent().lastPathComponent)")
        }
        return parts.joined(separator: ", ")
    }
}
