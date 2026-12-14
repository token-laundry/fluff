import Foundation

/// A large file or folder that no cleanup rule says anything about.
public struct UncoveredItem: Sendable, Equatable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    public let bytes: Int64
    public let isDirectory: Bool

    public init(url: URL, bytes: Int64, isDirectory: Bool) {
        self.url = url
        self.bytes = bytes
        self.isDirectory = isDirectory
    }
}

/// Finds the largest things in a scan that the rules do not cover, so the user sees where the
/// rest of the space went and can look at it in Explore. It only reads the scan result.
public enum UncoveredSpace {
    /// Folders are opened down to this depth below the scan root, so the list names
    /// `Library/Application Support/Example` and not just `Library`.
    static let namingDepth = 3
    /// A folder that holds rule matches is opened further, down to this depth, to reach the
    /// parts of it that no rule matched.
    static let maximumDepth = 6

    /// The largest uncovered items, largest first. An item is left out when it is a rule match,
    /// lies inside one, or is smaller than `minimumShare` of the scanned bytes.
    public static func largest(
        in tree: SizeTree, findings: [Finding], limit: Int = 5, minimumShare: Double = 0.01
    ) -> [UncoveredItem] {
        let matched = findings.flatMap(\.items).map(\.url)
        let minimum = Int64(Double(tree.root.bytes) * minimumShare)
        var result: [UncoveredItem] = []

        func visit(_ node: SizeNode, depth: Int) {
            guard node.bytes >= max(minimum, 1) else { return }
            if matched.contains(where: { node.url.isSameOrInside($0) }) { return }
            let holdsMatch = matched.contains { $0.isSameOrInside(node.url) }
            let open = node.isDirectory && !node.children.isEmpty
                && (depth < namingDepth || (holdsMatch && depth < maximumDepth))
            if open {
                for child in node.children { visit(child, depth: depth + 1) }
            } else if depth > 0, !holdsMatch {
                result.append(UncoveredItem(url: node.url, bytes: node.bytes, isDirectory: node.isDirectory))
            }
        }
        visit(tree.root, depth: 0)
        return Array(result.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.url.path < $1.url.path }.prefix(max(0, limit)))
    }
}
