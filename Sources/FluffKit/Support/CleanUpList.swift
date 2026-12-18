import Foundation

/// The findings of one tier, as one section of the Clean up list.
public struct CleanUpGroup: Sendable, Equatable, Identifiable {
    public var id: Tier { tier }
    public let tier: Tier
    /// Largest first.
    public let findings: [Finding]

    public var bytes: Int64 { findings.reduce(0) { $0 + $1.bytes } }

    public init(tier: Tier, findings: [Finding]) {
        self.tier = tier
        self.findings = findings
    }
}

/// How many findings are selected and what they add up to.
public struct CleanUpTotals: Sendable, Equatable {
    public let count: Int
    /// Sum of the sizes seen at scan time.
    public let bytes: Int64

    public init(count: Int, bytes: Int64) {
        self.count = count
        self.bytes = bytes
    }
}

/// What the Clean up list shows and in which order.
public enum CleanUpList {
    /// The tiers that can be cleaned, in list order. Manual findings are never offered.
    public static let tiers: [Tier] = [.safe, .review]

    /// Safe first, then Review, each largest first. Empty tiers are left out.
    /// A `filter` keeps only that tier, and a filter for the manual tier shows nothing.
    public static func groups(_ findings: [Finding], filter: Tier? = nil) -> [CleanUpGroup] {
        tiers.compactMap { tier in
            if let filter, filter != tier { return nil }
            let matching = findings
                .filter { $0.rule.tier == tier }
                .sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
            return matching.isEmpty ? nil : CleanUpGroup(tier: tier, findings: matching)
        }
    }

    /// Every finding the list shows under `filter`, in list order.
    public static func visible(_ findings: [Finding], filter: Tier? = nil) -> [Finding] {
        groups(findings, filter: filter).flatMap(\.findings)
    }
}

/// Which findings are ticked in the Clean up list.
///
/// A finding starts ticked only when `Finding.preselected` says so. After that only the user
/// changes it: a new scan keeps the choice for findings that are still there.
///
/// A ticked finding can leave out some of its paths. Then only the rest is planned, and the
/// finding counts with the size of the rest.
public struct CleanUpSelection: Sendable, Equatable {
    public private(set) var selected: Set<String> = []
    /// Finding id to the ids of its items that are left out. Only ticked findings have an
    /// entry, and never one that leaves out every item.
    public private(set) var excluded: [String: Set<String>] = [:]
    /// Ids that were already offered, so a later scan does not tick them again.
    private var known: Set<String> = []

    public init() {}

    /// A selection for `findings` with their defaults applied.
    public init(findings: [Finding]) {
        reconcile(with: findings)
    }

    /// Takes in a new set of findings: new ones get their default, vanished ones are dropped.
    public mutating func reconcile(with findings: [Finding]) {
        let offered = findings.filter { CleanUpList.tiers.contains($0.rule.tier) }
        let ids = Set(offered.map(\.id))
        selected.formIntersection(ids)
        for finding in offered where !known.contains(finding.id) && finding.preselected {
            selected.insert(finding.id)
        }
        known = ids
        for finding in offered {
            guard let left = excluded[finding.id] else { continue }
            let still = left.intersection(finding.items.map(\.id))
            if still.isEmpty {
                excluded[finding.id] = nil
            } else if still.count == finding.items.count {
                selected.remove(finding.id)
                excluded[finding.id] = nil
            } else {
                excluded[finding.id] = still
            }
        }
        excluded = excluded.filter { selected.contains($0.key) }
    }

    public func contains(_ id: String) -> Bool {
        selected.contains(id)
    }

    /// Ticks or unticks one finding with all of its paths. An id that was never offered is
    /// not accepted.
    public mutating func set(_ id: String, selected isSelected: Bool) {
        excluded[id] = nil
        if isSelected {
            guard known.contains(id) else { return }
            selected.insert(id)
        } else {
            selected.remove(id)
        }
    }

    public mutating func setAll(_ findings: [Finding], selected isSelected: Bool) {
        for finding in findings {
            set(finding.id, selected: isSelected)
        }
    }

    /// Whether one path of `finding` is ticked.
    public func contains(item itemID: String, of finding: Finding) -> Bool {
        selected.contains(finding.id) && !(excluded[finding.id]?.contains(itemID) ?? false)
    }

    /// Whether `finding` is ticked with some of its paths left out.
    public func isPartial(_ finding: Finding) -> Bool {
        selected.contains(finding.id) && excluded[finding.id] != nil
    }

    /// Ticks or unticks one path of `finding`. Ticking a path of an unticked finding ticks the
    /// finding with that path alone, and unticking the last path unticks the finding.
    public mutating func set(item itemID: String, of finding: Finding, selected isSelected: Bool) {
        let all = Set(finding.items.map(\.id))
        guard known.contains(finding.id), all.contains(itemID) else { return }
        var left = selected.contains(finding.id) ? (excluded[finding.id] ?? []) : all
        if isSelected { left.remove(itemID) } else { left.insert(itemID) }
        if left.count == all.count {
            selected.remove(finding.id)
            excluded[finding.id] = nil
        } else {
            selected.insert(finding.id)
            excluded[finding.id] = left.isEmpty ? nil : left
        }
    }

    /// The ticked findings among `findings`, in the order given, each with only its ticked paths.
    ///
    /// A ticked path that lies inside a ticked path of another finding is left out: removing
    /// the enclosing one removes it too, so it is neither counted nor planned twice. A
    /// finding that loses every path this way is left out as a whole.
    public func selected(in findings: [Finding]) -> [Finding] {
        Self.withoutNested(findings.filter { selected.contains($0.id) }.map { $0.excluding(excluded[$0.id] ?? []) })
    }

    /// `findings` without the items that lie inside an item of another one of them.
    static func withoutNested(_ findings: [Finding]) -> [Finding] {
        guard findings.count > 1 else { return findings }
        var owner: [String: String] = [:]
        for finding in findings {
            for item in finding.items { owner[item.url.comparablePath] = owner[item.url.comparablePath] ?? finding.id }
        }
        func isNested(_ item: Item, of finding: Finding) -> Bool {
            var url = item.url.deletingLastPathComponent()
            while url.pathComponents.count > 1 {
                if let other = owner[url.comparablePath], other != finding.id { return true }
                url = url.deletingLastPathComponent()
            }
            return false
        }
        return findings.compactMap { finding in
            let nested = Set(finding.items.filter { isNested($0, of: finding) }.map(\.id))
            guard !nested.isEmpty else { return finding }
            return nested.count == finding.items.count ? nil : finding.excluding(nested)
        }
    }

    public func totals(in findings: [Finding]) -> CleanUpTotals {
        let chosen = selected(in: findings)
        return CleanUpTotals(count: chosen.count, bytes: chosen.reduce(0) { $0 + $1.bytes })
    }

    /// Whether every one of `findings` is ticked with all of its paths. False for an empty list.
    public func containsAll(_ findings: [Finding]) -> Bool {
        !findings.isEmpty && findings.allSatisfy { selected.contains($0.id) && excluded[$0.id] == nil }
    }
}

/// Wording shared by the Clean up list, the confirmation sheet and the results.
public enum CleanUpText {
    /// The label of the checkbox that unlocks a plan with a data loss action.
    public static let dataLossAcknowledgement = "I understand this cannot be undone"
    /// One line per rule the scan could not check: its name and why.
    public static func notCheckedLines(_ rules: [UnavailableRule]) -> [String] {
        rules.map { "\($0.rule.name): \($0.reason.text)." }
    }

    /// The line under the sheet title that says how far the plan reaches. A command is run
    /// by its own tool, which decides what it removes, so the sheet cannot promise more.
    public static func scopeNote(hasCommand: Bool) -> String {
        hasCommand
            ? "Paths are removed exactly as listed. A command is run as shown, and its tool decides what it removes."
            : "Only what is listed here is touched."
    }

    /// The warning label on a list row whose rule loses data.
    public static let dataLossLabel = "Cannot be undone"

    /// The name a finding goes by: the rule name, plus the variant when the rule yields several
    /// findings, such as `Node modules (fresh)`.
    public static func title(_ finding: Finding) -> String {
        finding.variant.map { "\(finding.rule.name) (\($0))" } ?? finding.rule.name
    }

    /// `Used today`, `Used yesterday`, `Used 12 days ago`, `Used 3 months ago`, `Used 2 years ago`.
    /// Nil when the date is unknown.
    public static func lastUsed(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let days = Int(max(0, now.timeIntervalSince(date)) / 86_400)
        switch days {
        case 0: return "Used today"
        case 1: return "Used yesterday"
        case 2..<60: return "Used \(days) days ago"
        case 60..<730: return "Used \(days / 30) months ago"
        default: return "Used \(days / 365) years ago"
        }
    }

    /// The heading of a section of the confirmation sheet.
    public static func groupTitle(_ method: RemovalMethod) -> String {
        switch method {
        case .delete: "Deleted for good"
        case .command: "Cleaned by its own tool"
        case .trash: "Moved to the Trash"
        case .gitWorktree: "Removed by git"
        }
    }

    /// The destructive button. It says what will happen instead of a neutral "Run".
    public static func runButtonTitle(methods: Set<RemovalMethod>, actionCount: Int) -> String {
        if methods == [.trash] { return "Move \(count(actionCount, "item")) to the Trash" }
        if methods == [.delete] { return "Delete \(count(actionCount, "item"))" }
        if methods == [.command] { return "Run \(count(actionCount, "command"))" }
        if methods == [.gitWorktree] { return "Remove \(count(actionCount, "worktree"))" }
        return "Clean up with \(count(actionCount, "action"))"
    }

    public static func methodTitle(_ method: RemovalMethod) -> String {
        switch method {
        case .delete: "Delete"
        case .trash: "Trash"
        case .command: "Command"
        case .gitWorktree: "Git"
        }
    }

    /// What the method does, as a sentence for the expanded row.
    public static func methodDescription(_ method: RemovalMethod) -> String {
        switch method {
        case .delete: "Deleted permanently."
        case .trash: "Moved to the Trash. The space is freed when you empty the Trash."
        case .command: "Removed by the tool's own cleanup command."
        case .gitWorktree:
            "Removed by git with `git worktree remove`, never forced. Git refuses a worktree with modified or untracked files, and it deletes ignored files for good."
        }
    }

    /// The path with the home folder written as `~`.
    public static func displayPath(_ url: URL, home: URL) -> String {
        let path = url.path(percentEncoded: false).trimmingTrailingSlash
        let homePath = home.path(percentEncoded: false).trimmingTrailingSlash
        if path == homePath { return "~" }
        if !homePath.isEmpty, path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }

    /// The exact path or command line of a target.
    public static func target(_ target: CleanTarget, home: URL) -> String {
        switch target {
        case .path(let url, _): displayPath(url, home: home)
        case .command(let arguments): arguments.joined(separator: " ")
        }
    }

    /// `2 findings selected, 15.7 GB`, or `Nothing selected`.
    public static func selectionSummary(_ totals: CleanUpTotals) -> String {
        guard totals.count > 0 else { return "Nothing selected" }
        return "\(count(totals.count, "finding")) selected, \(ByteFormat.string(totals.bytes))"
    }

    /// Why the button counts more actions than findings are selected. Nil when the numbers agree.
    public static func actionCountNote(findingCount: Int, actionCount: Int) -> String? {
        guard actionCount > 0, findingCount > 0, actionCount != findingCount else { return nil }
        return actionCount > findingCount
            ? "\(count(actionCount, "action")): a finding with several paths gets one action per path."
            : "\(count(actionCount, "action")): a finding whose tool is not installed has nothing to run."
    }

    /// `Review 9 actions from 8 findings`, or `Review 1 action` when both counts agree.
    public static func reviewTitle(actionCount: Int, findingCount: Int) -> String {
        let actions = "Review \(count(actionCount, "action"))"
        return actionCount == findingCount ? actions : "\(actions) from \(count(findingCount, "finding"))"
    }

    /// `Review 2 actions`.
    public static func reviewButtonTitle(actionCount: Int) -> String {
        actionCount > 0 ? "Review \(count(actionCount, "action"))" : "Review actions"
    }

    /// `1 item`, `2 items`.
    public static func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }

    /// How one action ended, in plain words. Nil is an action that was never started.
    public static func outcome(_ outcome: ActionOutcome?, method: RemovalMethod) -> String {
        switch outcome {
        case nil:
            "Not run. The cleanup was stopped first."
        case .done:
            switch method {
            case .delete: "Deleted."
            case .trash: "Moved to the Trash."
            case .command: "Command finished."
            case .gitWorktree: "Removed by git."
            }
        case .refused(let reason):
            "Skipped: \(refusal(reason))"
        case .failed(let message):
            "Failed: \(message)."
        }
    }

    public static func refusal(_ reason: RefusalReason) -> String {
        switch reason {
        case .outsideHome: "the item is outside the home folder."
        case .outsideRuleRoot: "the item is not in a location this rule covers."
        case .denylisted: "the location is protected or on the ignore list."
        case .symlinkEscape: "a symbolic link leads somewhere else."
        case .containsGitTrackedFiles: "it contains files tracked by git."
        case .identityChanged: "the item changed since the scan. Scan again."
        case .owningAppRunning: "the app that owns this data is running. Quit it and try again."
        case .catalogUnavailable: "the rule catalog or the ignore list could not be loaded."
        }
    }
}

extension String {
    fileprivate var trimmingTrailingSlash: String {
        count > 1 && hasSuffix("/") ? String(dropLast()) : self
    }
}
