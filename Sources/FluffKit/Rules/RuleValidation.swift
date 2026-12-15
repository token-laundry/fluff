import Foundation

/// Locations no rule may cover, from the safety model in docs/design.md section 7.
/// Paths are relative to the home directory. Any `.git` component is denied as well.
///
/// "Anything git-tracked" cannot be checked from a rule file. The delete engine enforces it at removal time.
public enum ProtectedPaths {
    /// Read from the guard's list, so the two cannot drift apart.
    public static let homeRelative: [[String]] = GuardDenylist.userData.map {
        $0.split(separator: "/").map(String.init)
    }

    /// Whether `url` is, or lies inside, a folder Fluff keeps for itself.
    public static func isOwnData(_ url: URL, home: URL) -> Bool {
        let path = url.standardizedFileURL.path.lowercased()
        return GuardDenylist.ownData.contains { own in
            let root = home.appendingPathComponent(own).standardizedFileURL.path.lowercased()
            return path == root || path.hasPrefix(root + "/")
        }
    }

    /// Directory names denied wherever they appear.
    public static let anywhere: [String] = [".git"]

    /// The protected location `pattern` could reach, or nil when it stays clear of all of them.
    ///
    /// A pattern conflicts when it could match a protected path, something inside one,
    /// or a directory that contains one. `~/Library` is refused because it holds Keychains.
    public static func conflict(for pattern: PathPattern) -> String? {
        for component in pattern.components {
            for name in anywhere where PathPattern.matches(component, name) {
                return name
            }
        }
        for protected in homeRelative {
            let shared = min(protected.count, pattern.components.count)
            let overlaps = (0..<shared).allSatisfy { PathPattern.matches(pattern.components[$0], protected[$0]) }
            if overlaps {
                return "~/" + protected.joined(separator: "/")
            }
        }
        return nil
    }
}

/// One thing wrong with a rule file.
public enum RuleIssue: Sendable, Equatable, CustomStringConvertible {
    case unreadableFile(String)
    case invalidJSON(String)
    case unknownKey(String)
    case missingKey(String)
    case unknownTier(String)
    case unknownCategory(String)
    case unknownDetectKind(String)
    case unknownRemovalMethod(String)
    case notAnArgumentArray(String)
    case invalidId(String)
    case fileNameMismatch(expected: String)
    case duplicateId(String)
    case emptyField(String)
    case missingDetectField(String)
    case pathNotUnderHome(String)
    case pathNotNormalized(String)
    case pathProtected(path: String, protected: String)
    case invalidCommand(String)
    case invalidMinSize(String)
    case removalNeedsCommand
    case removalCommandNotAllowed
    case invalidFallback
    case invalidSubpath(String)
    case invalidMarker(String)
    case commandRuleNeedsCommandRemoval
    case orphanNeedsReviewAndTrash
    case dataLossNeedsReviewTier
    case dataLossWithDeleteFallback
    case gitWorktreeNeedsOwnRemoval
    case gitWorktreeRemovalNeedsOwnDetect
    case gitWorktreeNeedsReviewTier
    case gitWorktreeNeedsDataLoss
    case gitWorktreeFieldNotAllowed(String)
    case invalidStaleDays

    public var description: String {
        switch self {
        case .unreadableFile(let reason): "file cannot be read: \(reason)"
        case .invalidJSON(let reason): "not a valid rule: \(reason)"
        case .unknownKey(let key): "unknown key `\(key)`"
        case .missingKey(let key): "missing key `\(key)`"
        case .unknownTier(let value): "unknown tier `\(value)`"
        case .unknownCategory(let value): "unknown category `\(value)`"
        case .unknownDetectKind(let value): "unknown detect kind `\(value)`"
        case .unknownRemovalMethod(let value): "unknown removal method `\(value)`"
        case .notAnArgumentArray(let key): "`\(key)` must be an array of strings, one per argument"
        case .invalidId(let id): "id `\(id)` must look like `tool.thing`: lowercase letters, digits and dashes, dot separated"
        case .fileNameMismatch(let expected): "file must be named `\(expected)`"
        case .duplicateId(let id): "id `\(id)` is used by more than one rule"
        case .emptyField(let key): "`\(key)` must not be empty"
        case .invalidSubpath(let value): "subpath `\(value)` must be a plain directory name"
        case .invalidMarker(let value): "marker `\(value)` must be a plain file name, or `*` and a suffix such as `*.csproj`"
        case .missingDetectField(let key): "detect needs `\(key)` for this kind"
        case .pathNotUnderHome(let path): "path `\(path)` must start with `~/`"
        case .pathNotNormalized(let path): "path `\(path)` must not contain `.`, `..` or `**`"
        case .pathProtected(let path, let protected): "path `\(path)` reaches the protected location `\(protected)`"
        case .invalidCommand(let reason): "invalid command: \(reason)"
        case .invalidMinSize(let value): "minSize `\(value)` is not a size such as `500MB`"
        case .removalNeedsCommand: "remove kind `command` needs a `command` array"
        case .removalCommandNotAllowed: "remove `command` is only allowed when the kind is `command`"
        case .invalidFallback: "fallback is only allowed for kind `command` and must be `delete` or `trash`"
        case .commandRuleNeedsCommandRemoval: "a rule detected by command can only be removed by command"
        case .orphanNeedsReviewAndTrash: "an orphan rule must have tier `review` and remove kind `trash`"
        case .dataLossNeedsReviewTier: "a rule with `dataLoss` must be tier `review`"
        case .dataLossWithDeleteFallback: "a rule with `dataLoss` may not fall back to `delete`"
        case .gitWorktreeNeedsOwnRemoval: "a rule detected as `git-worktree` can only be removed by `git-worktree`"
        case .gitWorktreeRemovalNeedsOwnDetect: "remove kind `git-worktree` is only allowed for a rule detected as `git-worktree`"
        case .gitWorktreeNeedsReviewTier: "a `git-worktree` rule must be tier `review`"
        case .gitWorktreeNeedsDataLoss: "a `git-worktree` rule must say in `dataLoss` what git removes for good"
        case .gitWorktreeFieldNotAllowed(let key): "`\(key)` is not allowed in a `git-worktree` rule"
        case .invalidStaleDays: "`staleDays` must be at least 1"
        }
    }
}

/// A problem found while loading the catalog, with where it came from.
public struct RuleProblem: Sendable, Equatable, CustomStringConvertible {
    /// File name of the rule, when it came from a file.
    public let file: String?
    public let ruleId: String?
    public let issue: RuleIssue

    public init(file: String?, ruleId: String?, issue: RuleIssue) {
        self.file = file
        self.ruleId = ruleId
        self.issue = issue
    }

    public var description: String {
        let place = file ?? ruleId ?? "rule"
        return "\(place): \(issue)"
    }
}

/// Checks rules against the schema and the safety model.
public enum RuleValidator {
    /// Executables a rule may never run, because they would run arbitrary code or escalate.
    static let forbiddenTools: Set<String> = [
        "sh", "bash", "zsh", "fish", "dash", "ksh", "csh", "tcsh",
        "env", "sudo", "su", "doas", "osascript", "xargs", "rm", "eval", "exec",
    ]

    /// Issues of one rule on its own. Uniqueness across the catalog is checked by `RuleCatalog`.
    public static func issues(for rule: Rule) -> [RuleIssue] {
        var issues: [RuleIssue] = []

        if !isValidId(rule.id) { issues.append(.invalidId(rule.id)) }
        for (key, value) in [("name", rule.name), ("why", rule.why), ("restore", rule.restore)]
        where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.emptyField(key))
        }
        if let minSize = rule.minSize, ByteSize.parse(minSize) == nil {
            issues.append(.invalidMinSize(minSize))
        }

        issues += detectIssues(rule.detect)
        issues += removalIssues(rule.remove, detect: rule.detect)
        issues += OrphanMatcher.ruleIssues(rule)
        issues += dataLossIssues(rule)
        issues += gitWorktreeIssues(rule)
        return issues
    }

    /// Whether `id` looks like `tool.thing`.
    public static func isValidId(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.first != "-" && part.last != "-"
                && part.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" }
        }
    }

    /// Issues of a single rule path.
    public static func pathIssues(_ path: String) -> [RuleIssue] {
        guard let pattern = PathPattern(path) else { return [.pathNotUnderHome(path)] }
        if pattern.components.contains(where: { $0 == "." || $0 == ".." || $0.contains("**") }) {
            return [.pathNotNormalized(path)]
        }
        if let protected = ProtectedPaths.conflict(for: pattern) {
            return [.pathProtected(path: path, protected: protected)]
        }
        return []
    }

    /// Issues of a command argument array.
    public static func commandIssues(_ command: [String]?, key: String) -> [RuleIssue] {
        guard let command, let tool = command.first else { return [.emptyField(key)] }
        if tool.isEmpty || tool.contains("/") || tool.contains(where: \.isWhitespace) {
            return [.invalidCommand("`\(tool)` must be a bare tool name, found through the fixed executable lookup")]
        }
        if forbiddenTools.contains(tool) {
            return [.invalidCommand("`\(tool)` is not allowed")]
        }
        if command.contains(where: { $0.contains("\0") }) {
            return [.invalidCommand("arguments must not contain NUL")]
        }
        return []
    }

    /// Issues of the optional `dataLoss` field. A rule without it has none.
    private static func dataLossIssues(_ rule: Rule) -> [RuleIssue] {
        guard let dataLoss = rule.dataLoss else { return [] }
        var issues: [RuleIssue] = []
        if dataLoss.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.emptyField("dataLoss")) }
        if rule.tier != .review { issues.append(.dataLossNeedsReviewTier) }
        if rule.remove.fallback == .delete { issues.append(.dataLossWithDeleteFallback) }
        return issues
    }

    /// A `git-worktree` rule is the only kind that may act on a directory with a `.git` file,
    /// so nothing about it is left open: its own detect and removal kinds together, no
    /// fallback, no command or path of its own, tier Review and a `dataLoss` text.
    private static func gitWorktreeIssues(_ rule: Rule) -> [RuleIssue] {
        let detects = rule.detect.kind == .gitWorktree
        let removes = rule.remove.kind == .gitWorktree
        guard detects || removes || rule.remove.fallback == .gitWorktree else { return [] }
        var issues: [RuleIssue] = []
        if detects && !removes { issues.append(.gitWorktreeNeedsOwnRemoval) }
        if !detects && removes { issues.append(.gitWorktreeRemovalNeedsOwnDetect) }
        guard detects else { return issues }
        if rule.tier != .review { issues.append(.gitWorktreeNeedsReviewTier) }
        if rule.dataLoss == nil { issues.append(.gitWorktreeNeedsDataLoss) }
        if let days = rule.detect.staleDays, days < 1 { issues.append(.invalidStaleDays) }
        let detect = rule.detect
        let set: [(String, Bool)] = [
            ("detect.paths", detect.paths != nil), ("detect.names", detect.names != nil),
            ("detect.markers", detect.markers != nil), ("detect.subpaths", detect.subpaths != nil),
            ("detect.extensions", detect.extensions != nil), ("detect.minAgeDays", detect.minAgeDays != nil),
            ("detect.command", detect.command != nil), ("detect.sizeField", detect.sizeField != nil),
            ("detect.filter", detect.filter != nil), ("detect.pathField", detect.pathField != nil),
        ]
        for (key, isSet) in set where isSet { issues.append(.gitWorktreeFieldNotAllowed(key)) }
        return issues
    }

    private static func detectIssues(_ detect: Detect) -> [RuleIssue] {
        var issues: [RuleIssue] = []
        switch detect.kind {
        case .paths:
            guard let paths = detect.paths, !paths.isEmpty else { return [.missingDetectField("paths")] }
            for path in paths { issues += pathIssues(path) }
        case .command:
            issues += commandIssues(detect.command, key: "detect.command")
            if let field = detect.sizeField, field.isEmpty { issues.append(.emptyField("detect.sizeField")) }
            if let field = detect.pathField, field.isEmpty { issues.append(.emptyField("detect.pathField")) }
        case .artifact:
            if detect.names?.isEmpty ?? true { issues.append(.missingDetectField("names")) }
            if detect.markers?.isEmpty ?? true { issues.append(.missingDetectField("markers")) }
            for marker in detect.markers ?? [] where !ArtifactMarker.isValid(marker) {
                issues.append(.invalidMarker(marker))
            }
            for subpath in detect.subpaths ?? []
            where subpath.isEmpty || subpath.contains("/") || subpath.hasPrefix(".") || PathPattern.isGlob(subpath) {
                issues.append(.invalidSubpath(subpath))
            }
        case .downloads:
            if detect.extensions?.isEmpty ?? true { issues.append(.missingDetectField("extensions")) }
        case .orphan, .gitWorktree:
            break
        }
        if detect.kind != .paths, let paths = detect.paths {
            for path in paths { issues += pathIssues(path) }
        }
        return issues
    }

    private static func removalIssues(_ remove: Removal, detect: Detect) -> [RuleIssue] {
        var issues: [RuleIssue] = []
        if remove.kind == .command {
            if remove.command == nil {
                issues.append(.removalNeedsCommand)
            } else {
                issues += commandIssues(remove.command, key: "remove.command")
            }
        } else if remove.command != nil {
            issues.append(.removalCommandNotAllowed)
        }
        if let fallback = remove.fallback, remove.kind != .command || fallback == .command || fallback == .gitWorktree {
            issues.append(.invalidFallback)
        }
        if detect.kind == .command {
            if remove.kind != .command { issues.append(.commandRuleNeedsCommandRemoval) }
            if remove.fallback != nil { issues.append(.invalidFallback) }
        }
        return issues
    }
}
