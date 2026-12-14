import CoreGraphics
import Foundation
import FluffKit

/// One rectangle of the Explore treemap.
struct ExploreTile: Identifiable {
    enum Content {
        /// A file or folder from the scan.
        case node(SizeNode)
        /// Small items merged into one tile, inside the folder with `parentID`.
        case other(parentID: String)
    }

    let id: String
    let content: Content
    let rect: CGRect
    let bytes: Int64
    /// 1 for the current folder's children, 2 for their children.
    let level: Int
    /// Safe or Review when a rule matches, nil for neutral.
    let tier: Tier?
    /// Position of the top level item this tile belongs to, among the current folder's children.
    /// Picks the tile's color, shared with the outline row. Nil for merged small items.
    let colorIndex: Int?
    /// For a folder whose children are drawn inside it: the strip its name goes in.
    let headerRect: CGRect?

    var node: SizeNode? {
        if case .node(let node) = content { return node }
        return nil
    }

    var name: String {
        switch content {
        case .node(let node): node.url.lastPathComponent
        case .other: "Smaller items"
        }
    }
}

/// Builds the two level treemap for a folder from `TreemapLayout`.
enum ExploreTileBuilder {
    /// Items whose tile would be under this share of the whole view are merged into "other".
    static let minimumShareOfView = 0.005
    /// The largest items of a folder that keep their own tile even when under that share, so a
    /// folder of many equal small items still shows some of them.
    static let keepLargest = 12
    /// Those kept items still need this share of the view, or they would be slivers.
    static let keptMinimumShareOfView = 0.00125
    /// Height of the name strip on top of a folder tile whose children are drawn.
    static let headerHeight: CGFloat = 20
    /// Gap between a folder tile's edge and its children.
    static let inset: CGFloat = 4
    /// A folder tile needs at least this much room before its children are drawn inside it.
    static let minimumNestedSide: CGFloat = 36

    static func tiles(for folder: SizeNode, in bounds: CGRect, tier: (SizeNode) -> Tier?) -> [ExploreTile] {
        let viewArea = Double(bounds.width * bounds.height)
        let limits = Limits(minimumArea: viewArea * minimumShareOfView, keptMinimumArea: viewArea * keptMinimumShareOfView)
        var result: [ExploreTile] = []
        var nested: [ExploreTile] = []
        let colorIndexes = Dictionary(
            folder.children.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })

        for tile in layout(folder, in: bounds, limits: limits) {
            switch tile.content {
            case .other:
                result.append(otherTile(parent: folder, rect: tile.rect, bytes: tile.bytes, level: 1))
            case .node(let child):
                let childTier = tier(child)
                let colorIndex = colorIndexes[child.id]
                var header: CGRect?
                let room = tile.rect.insetBy(dx: inset, dy: inset)
                if child.isDirectory, !child.children.isEmpty,
                    room.width >= minimumNestedSide, room.height >= minimumNestedSide + headerHeight
                {
                    header = CGRect(x: room.minX, y: room.minY, width: room.width, height: headerHeight)
                    let inner = CGRect(
                        x: room.minX, y: room.minY + headerHeight,
                        width: room.width, height: room.height - headerHeight)
                    for grandchild in layout(child, in: inner, limits: limits) {
                        switch grandchild.content {
                        case .other:
                            nested.append(
                                otherTile(
                                    parent: child, rect: grandchild.rect, bytes: grandchild.bytes, level: 2,
                                    colorIndex: colorIndex))
                        case .node(let node):
                            nested.append(
                                ExploreTile(
                                    id: node.id, content: .node(node), rect: grandchild.rect, bytes: node.bytes,
                                    level: 2, tier: tier(node), colorIndex: colorIndex, headerRect: nil))
                        }
                    }
                }
                result.append(
                    ExploreTile(
                        id: child.id, content: .node(child), rect: tile.rect, bytes: child.bytes,
                        level: 1, tier: childTier, colorIndex: colorIndex, headerRect: header))
            }
        }
        // Level 2 after level 1, so drawing in order paints children over their folder.
        return result + nested
    }

    /// The topmost tile at `point`.
    static func hit(_ tiles: [ExploreTile], at point: CGPoint) -> ExploreTile? {
        tiles.last { $0.rect.contains(point) }
    }

    // MARK: Private

    private struct LaidOut {
        enum Content {
            case node(SizeNode)
            case other
        }

        let content: Content
        let rect: CGRect
        let bytes: Int64
    }

    /// Lays out a folder's children. Bytes the folder holds in items too small to be listed in
    /// the scan tree are added as one more entry, so every tile keeps its true share.
    private struct Limits {
        let minimumArea: Double
        let keptMinimumArea: Double
    }

    private static func layout(_ folder: SizeNode, in rect: CGRect, limits: Limits) -> [LaidOut] {
        let children = folder.children
        var sizes = children.map(\.bytes)
        let listed = sizes.reduce(0, +)
        let unlisted = folder.bytes - listed
        if unlisted > 0 { sizes.append(unlisted) }

        return TreemapLayout.squarify(
            sizes: sizes, in: rect, minimumArea: limits.minimumArea,
            keepLargest: keepLargest, keptMinimumArea: limits.keptMinimumArea).map { tile in
            switch tile.content {
            case .item(let index) where index < children.count:
                LaidOut(content: .node(children[index]), rect: tile.rect, bytes: tile.size)
            case .item, .other:
                LaidOut(content: .other, rect: tile.rect, bytes: tile.size)
            }
        }
    }

    private static func otherTile(
        parent: SizeNode, rect: CGRect, bytes: Int64, level: Int, colorIndex: Int? = nil
    ) -> ExploreTile {
        ExploreTile(
            id: parent.id + "/\u{0}other", content: .other(parentID: parent.id), rect: rect,
            bytes: bytes, level: level, tier: nil, colorIndex: colorIndex, headerRect: nil)
    }
}
