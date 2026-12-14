import Foundation

/// One removable thing a rule matched.
public struct Item: Sendable, Equatable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    public let bytes: Int64
    /// Inode at scan time. The delete engine refuses the item if it differs later.
    public let inode: UInt64?
    public let modified: Date?

    public init(url: URL, bytes: Int64, inode: UInt64?, modified: Date?) {
        self.url = url
        self.bytes = bytes
        self.inode = inode
        self.modified = modified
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
