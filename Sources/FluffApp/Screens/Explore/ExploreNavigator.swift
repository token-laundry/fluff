import Foundation
import FluffKit
import Observation
import os

/// One row of the Explore outline: a node and how deep it sits below the current folder.
struct ExploreRow: Identifiable {
    let node: SizeNode
    /// 0 for the current folder's children.
    let depth: Int
    /// Position of the top level item this row sits under. Picks its color, shared with the treemap.
    let colorIndex: Int
    var id: String { node.id }
}

/// What the Explore screen is looking at: the current folder, the breadcrumb back to the scan
/// root, the shared selection between treemap and outline, and which outline rows are open.
@MainActor
@Observable
final class ExploreNavigator {
    /// Scan root first, current folder last. Never empty.
    private(set) var path: [SizeNode]
    /// Selected node id (its path). Shared by treemap and outline.
    var selectedID: String? {
        didSet { if selectedID != oldValue { ensureSelectionVisible() } }
    }
    /// Outline rows that are open, by node id.
    private(set) var expanded: Set<String> = []
    /// Visible outline rows, largest first within each level.
    private(set) var rows: [ExploreRow] = []
    private var rowsByID: [String: ExploreRow] = [:]

    /// Rule matches by item path. Only Safe and Review get a color.
    private var matches: [String: Finding] = [:]
    /// Bumped when matches change, so cached tiles are rebuilt.
    private(set) var matchesVersion = 0

    @ObservationIgnored private var tileCache: (key: TileCacheKey, tiles: [ExploreTile])?
    @ObservationIgnored private let log = Logger(subsystem: "dev.tokenlaundry.fluff", category: "explore")

    private struct TileCacheKey: Equatable {
        let folderID: String
        let size: CGSize
        let matchesVersion: Int
    }

    init(root: SizeNode) {
        path = [root]
        rebuildRows()
    }

    var root: SizeNode { path[0] }
    var current: SizeNode { path[path.count - 1] }
    var canGoUp: Bool { path.count > 1 }

    var selectedNode: SizeNode? {
        selectedID.flatMap { rowsByID[$0]?.node }
    }

    // MARK: Navigation

    /// Whether a node can be opened as the current folder.
    func canOpen(_ node: SizeNode) -> Bool {
        node.isDirectory && !node.children.isEmpty
    }

    /// Makes `node` the current folder. It must be a child or a deeper descendant of the
    /// current folder, which is always true for anything shown in the treemap or the outline.
    func open(_ node: SizeNode) {
        guard canOpen(node), let chain = chain(from: current, to: node.id) else { return }
        let start = ContinuousClock.now
        path.append(contentsOf: chain)
        expanded = []
        selectedID = nil
        rebuildRows()
        log.debug("open: \(node.children.count) children, rows rebuilt in \(Self.milliseconds(since: start)) ms")
    }

    /// Goes back to the folder at `level` of the breadcrumb, selecting the folder we came from.
    func goBack(toLevel level: Int) {
        guard level >= 0, level < path.count - 1 else { return }
        let cameFrom = path[level + 1].id
        path.removeSubrange((level + 1)...)
        expanded = []
        rebuildRows()
        selectedID = cameFrom
    }

    func goUp() {
        goBack(toLevel: path.count - 2)
    }

    // MARK: Outline

    func isExpanded(_ id: String) -> Bool { expanded.contains(id) }

    func setExpanded(_ id: String, _ open: Bool) {
        guard let row = rowsByID[id], canOpen(row.node) else { return }
        if open { expanded.insert(id) } else { collapse(id) }
        rebuildRows()
    }

    /// Left arrow: collapse the selected row, or move to its parent row.
    func collapseOrSelectParent() {
        guard let id = selectedID, let row = rowsByID[id] else { return }
        if expanded.contains(id) {
            setExpanded(id, false)
        } else if row.depth > 0 {
            let parentID = row.node.url.deletingLastPathComponent().path
            if rowsByID[parentID] != nil { selectedID = parentID }
        }
    }

    // MARK: Rule matches

    func update(findings: [Finding]) {
        var byPath: [String: Finding] = [:]
        for finding in findings where finding.rule.tier != .manual {
            for item in finding.items {
                byPath[item.url.standardizedFileURL.path] = finding
            }
        }
        matches = byPath
        matchesVersion += 1
    }

    /// The finding that covers `node`, through the node itself or one of its parents.
    func finding(for node: SizeNode) -> Finding? {
        guard !matches.isEmpty else { return nil }
        let rootPath = root.url.path
        var candidate = node.url.path
        while candidate.count >= rootPath.count {
            if let finding = matches[candidate] { return finding }
            let parent = (candidate as NSString).deletingLastPathComponent
            if parent == candidate { break }
            candidate = parent
        }
        return nil
    }

    // MARK: Treemap

    /// Tiles for the current folder in a view of `size`. Cached until the folder, the size or
    /// the rule matches change, so selection changes only redraw.
    func tiles(in size: CGSize) -> [ExploreTile] {
        let key = TileCacheKey(folderID: current.id, size: size, matchesVersion: matchesVersion)
        if let cache = tileCache, cache.key == key { return cache.tiles }
        let start = ContinuousClock.now
        let tiles = ExploreTileBuilder.tiles(for: current, in: CGRect(origin: .zero, size: size)) { [self] node in
            finding(for: node)?.rule.tier
        }
        tileCache = (key, tiles)
        log.debug("layout: \(tiles.count) tiles for \(self.current.children.count) children in \(Self.milliseconds(since: start)) ms")
        return tiles
    }

    /// Selecting a tile in the treemap. A tile inside a folder opens that folder's outline row.
    func select(_ tile: ExploreTile) {
        switch tile.content {
        case .node(let node):
            selectedID = node.id
        case .other(let parentID):
            selectedID = parentID == current.id ? nil : parentID
        }
    }

    // MARK: Private

    private func collapse(_ id: String) {
        expanded = expanded.filter { $0 != id && !$0.hasPrefix(id + "/") }
        if let selected = selectedID, selected.hasPrefix(id + "/") { selectedID = id }
    }

    /// Opens the outline rows above the selection so the selected row exists.
    private func ensureSelectionVisible() {
        guard let id = selectedID, rowsByID[id] == nil, let chain = chain(from: current, to: id) else { return }
        for node in chain.dropLast() { expanded.insert(node.id) }
        rebuildRows()
    }

    /// Nodes from just below `start` down to the node with `id`, or nil if it is not below `start`.
    private func chain(from start: SizeNode, to id: String) -> [SizeNode]? {
        var result: [SizeNode] = []
        var node = start
        while node.id != id {
            guard id.hasPrefix(node.id == "/" ? "/" : node.id + "/"),
                let next = node.children.first(where: { id == $0.id || id.hasPrefix($0.id + "/") })
            else { return nil }
            result.append(next)
            node = next
        }
        return result
    }

    private func rebuildRows() {
        var result: [ExploreRow] = []
        result.reserveCapacity(current.children.count)
        func add(_ nodes: [SizeNode], depth: Int, colorIndex: Int?) {
            for (offset, node) in nodes.enumerated() {
                let index = colorIndex ?? offset
                result.append(ExploreRow(node: node, depth: depth, colorIndex: index))
                if expanded.contains(node.id) { add(node.children, depth: depth + 1, colorIndex: index) }
            }
        }
        add(current.children, depth: 0, colorIndex: nil)
        rows = result
        rowsByID = Dictionary(result.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    }
}
