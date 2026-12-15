import Foundation

/// How much thought a cleanup needs. See the safety model in docs/design.md.
public enum Tier: String, Sendable, Codable, CaseIterable {
    /// Regenerates by itself and holds no user state.
    case safe
    /// Comes back at a cost: a download, a rebuild, a pull.
    case review
    /// User data. Shown in the explorer, never recommended.
    case manual
}

/// The catalog section a rule belongs to.
public enum RuleCategory: String, Sendable, Codable, CaseIterable {
    case ai
    case containers
    case languages
    case appleDev = "apple-dev"
    case packageManagers = "package-managers"
    case apps
    case browsers
    case design
    case cloud
    case system
    case leftovers
}

/// How a rule finds what it covers.
public enum DetectKind: String, Sendable, Codable, CaseIterable {
    /// Fixed paths and globs under the home directory.
    case paths
    /// Rebuildable project directories found during a full scan.
    case artifact
    /// Files in the Downloads folder by extension and age.
    case downloads
    /// Size reported by an external tool.
    case command
    /// Data of apps that are no longer installed.
    case orphan
    /// Linked git worktrees found during a full scan.
    case gitWorktree = "git-worktree"
}

/// The `detect` part of a rule. Which fields apply depends on `kind`.
public struct Detect: Sendable, Codable, Equatable {
    public var kind: DetectKind
    /// `paths`: locations starting with `~/`, globs allowed.
    public var paths: [String]?
    /// `artifact`: directory names to look for, such as `node_modules`.
    public var names: [String]?
    /// `artifact`: files of which one must exist next to the directory, such as `package.json`.
    /// A plain file name, or `*` and a suffix such as `*.csproj` for any file that ends with it.
    public var markers: [String]?
    /// `artifact`: when set, only these directories directly inside the artifact are removed,
    /// such as `providers` inside `.terraform`. The artifact itself and the rest of it stay.
    public var subpaths: [String]?
    /// `artifact` and `git-worktree`: days without a change in the project or the worktree
    /// before it counts as stale.
    public var staleDays: Int?
    /// `downloads`: file extensions without the dot.
    public var extensions: [String]?
    /// `downloads`: minimum age in days.
    public var minAgeDays: Int?
    /// `command`: executable and arguments that report a size.
    public var command: [String]?
    /// `command`: the JSON key or the `Label:` in the output that holds the size, such as `Reclaimable`.
    /// Without it the first size in the output is used.
    public var sizeField: String?
    /// `command`: for JSON output, only objects whose fields equal these values are counted,
    /// such as `{"Type": "Build Cache"}`.
    public var filter: [String: String]?
    /// `command`: for JSON output, the key whose values are the paths the tool would remove, at
    /// any depth, such as `dataPath`. The size is then what those paths hold on disk, for tools
    /// that list what they would remove without saying how large it is. Paths outside the home
    /// folder are not counted.
    public var pathField: String?

    public init(
        kind: DetectKind,
        paths: [String]? = nil,
        names: [String]? = nil,
        markers: [String]? = nil,
        subpaths: [String]? = nil,
        staleDays: Int? = nil,
        extensions: [String]? = nil,
        minAgeDays: Int? = nil,
        command: [String]? = nil,
        sizeField: String? = nil,
        filter: [String: String]? = nil,
        pathField: String? = nil
    ) {
        self.pathField = pathField
        self.kind = kind
        self.paths = paths
        self.names = names
        self.markers = markers
        self.subpaths = subpaths
        self.staleDays = staleDays
        self.extensions = extensions
        self.minAgeDays = minAgeDays
        self.command = command
        self.sizeField = sizeField
        self.filter = filter
    }
}

/// A marker of an `artifact` rule: a plain file name such as `package.json`, or `*` followed by
/// a suffix that starts with a dot, such as `*.csproj`, for any file name that ends with it.
/// No other glob is supported.
public enum ArtifactMarker {
    /// The suffix of a `*suffix` marker. Nil for a plain name.
    public static func suffix(of marker: String) -> String? {
        marker.hasPrefix("*") ? String(marker.dropFirst()) : nil
    }

    /// Whether `marker` is a plain file name or `*` and a suffix such as `.csproj`.
    public static func isValid(_ marker: String) -> Bool {
        let literal = suffix(of: marker) ?? marker
        guard !literal.isEmpty, literal != ".", literal != "..", !literal.contains("/"), !PathPattern.isGlob(literal)
        else { return false }
        return suffix(of: marker) == nil || (literal.hasPrefix(".") && literal.count > 1)
    }

    /// Whether the entry `name` satisfies `marker`. Letter case counts. A suffix marker needs
    /// something in front of the suffix and never matches a hidden entry. An invalid marker
    /// matches nothing.
    public static func matches(_ marker: String, name: String) -> Bool {
        guard isValid(marker) else { return false }
        guard let suffix = suffix(of: marker) else { return name == marker }
        return name.count > suffix.count && name.hasSuffix(suffix) && !name.hasPrefix(".")
    }
}

/// How something is removed.
public enum RemovalMethod: String, Sendable, Codable, CaseIterable {
    /// Removed permanently.
    case delete
    /// Moved to the Trash. Space is freed when the Trash is emptied.
    case trash
    /// The owning tool's own cleanup command.
    case command
    /// `git worktree remove` for one linked worktree. The rule file holds no argument: the
    /// delete engine builds the argument list from the worktree it verified and the main
    /// repository that worktree's `.git` file points to. Never with `--force`.
    case gitWorktree = "git-worktree"
}

/// The `remove` part of a rule.
public struct Removal: Sendable, Codable, Equatable {
    public var kind: RemovalMethod
    /// Executable and arguments, when `kind` is `command`.
    public var command: [String]?
    /// What to do when the command's tool is not installed. Never `command`.
    public var fallback: RemovalMethod?

    public init(kind: RemovalMethod, command: [String]? = nil, fallback: RemovalMethod? = nil) {
        self.kind = kind
        self.command = command
        self.fallback = fallback
    }
}

/// One entry of the rule catalog: what it covers, why it is safe, how it comes back, how it is removed.
public struct Rule: Sendable, Codable, Equatable, Identifiable {
    /// Stable id such as `go.build-cache`. Used in history, the action log and `ignore.json`.
    public var id: String
    public var name: String
    public var category: RuleCategory
    public var tier: Tier
    public var detect: Detect
    public var remove: Removal
    /// Why removing this is acceptable, in plain language.
    public var why: String
    /// How the data comes back and what that costs.
    public var restore: String
    /// Findings smaller than this are not shown, for example `500MB`.
    public var minSize: String?
    /// What is gone for good when this rule runs, in one plain sentence. Absent for rules that lose nothing.
    /// A rule that sets it must be tier `review`, is never pre-selected and may not fall back to `delete`.
    public var dataLoss: String?

    public init(
        id: String,
        name: String,
        category: RuleCategory,
        tier: Tier,
        detect: Detect,
        remove: Removal,
        why: String,
        restore: String,
        minSize: String? = nil,
        dataLoss: String? = nil
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.tier = tier
        self.detect = detect
        self.remove = remove
        self.why = why
        self.restore = restore
        self.minSize = minSize
        self.dataLoss = dataLoss
    }
}
