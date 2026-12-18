import Foundation

/// One removable thing a rule matched.
public struct Item: Sendable, Equatable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    public let bytes: Int64
    /// Inode at scan time. The delete engine refuses the item if it differs later.
    public let inode: UInt64?
    public let modified: Date?
    /// Something the scan learned about this one item that the user should read before
    /// approving, such as a worktree that holds ignored files. Nil for most items.
    public let note: String?

    public init(url: URL, bytes: Int64, inode: UInt64?, modified: Date?, note: String? = nil) {
        self.url = url
        self.bytes = bytes
        self.inode = inode
        self.modified = modified
        self.note = note
    }
}

/// What a rule found on this machine.
public struct Finding: Sendable, Equatable, Identifiable {
    /// Unique within one scan: the rule id, plus the variant when a rule yields more than one finding.
    public var id: String { variant.map { "\(rule.id)#\($0)" } ?? rule.id }
    public let rule: Rule
    /// Tells apart several findings of one rule, for example `stale` and `fresh` project artifacts. Nil otherwise.
    public let variant: String?
    /// Empty when the size comes from a command instead of paths.
    public let items: [Item]
    public let bytes: Int64
    public let lastUsed: Date?
    /// Whether the finding starts selected in the Clean up list.
    /// Only safe tier findings may be, and fresh project artifacts never are.
    /// Always false when the rule has `dataLoss`, whatever the caller passed.
    public let preselected: Bool
    /// What is gone for good when this finding is cleaned, from the rule's `dataLoss`. Nil when nothing is.
    public var dataLoss: String? { rule.dataLoss }

    public init(rule: Rule, items: [Item], bytes: Int64, lastUsed: Date?, preselected: Bool, variant: String? = nil) {
        self.rule = rule
        self.variant = variant
        self.items = items
        self.bytes = bytes
        self.lastUsed = lastUsed
        self.preselected = preselected && rule.dataLoss == nil
    }
}

extension Finding {
    /// The same finding with only the items whose id is not in `excluded`, sized by what is
    /// left. Returns the finding unchanged when nothing of it is excluded.
    public func excluding(_ excluded: Set<String>) -> Finding {
        let kept = items.filter { !excluded.contains($0.id) }
        guard kept.count != items.count else { return self }
        return Finding(
            rule: rule, items: kept, bytes: kept.reduce(0) { $0 + $1.bytes }, lastUsed: lastUsed,
            preselected: preselected, variant: variant)
    }

    /// The note of the item `action` acts on. Nil for a command and for an item without one.
    public func note(for action: CleanAction) -> String? {
        guard case .path(let url, _) = action.target else { return nil }
        return items.first { $0.url == url }?.note
    }
}

/// Applies the rule catalog to a scan result.
public protocol RuleMatching: Sendable {
    /// Returns findings for every rule that matches. Never changes anything on disk.
    func findings(in tree: SizeTree) async throws -> [Finding]
    /// The same, plus the rules that gave no answer, such as a tool that is not running.
    /// The default reports none.
    func evaluate(_ tree: SizeTree) async throws -> RuleEvaluation
}

extension RuleMatching {
    public func evaluate(_ tree: SizeTree) async throws -> RuleEvaluation {
        RuleEvaluation(findings: try await findings(in: tree), unavailable: [])
    }
}
