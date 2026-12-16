import Foundation

/// One rebuildable project directory an `artifact` rule matched.
public struct ArtifactMatch: Sendable, Equatable {
    /// The artifact directory, sized from the scan tree.
    public let item: Item
    /// The directory that holds the artifact and the marker file.
    public let project: URL
    /// Newest change among the project's own files, the artifact directories left out.
    public let lastChange: Date?
    /// Whether the project went without a change for the rule's `staleDays`.
    /// False when `lastChange` is unknown.
    public let isStale: Bool

    public init(item: Item, project: URL, lastChange: Date?, isStale: Bool) {
        self.item = item
        self.project = project
        self.lastChange = lastChange
        self.isStale = isStale
    }
}

/// Finds rebuildable project directories (`node_modules`, `target`, `.venv`, ...) in a scan result.
///
/// Candidates, sizes and inodes come from the scan tree, so the disk is not walked again.
/// Disk is only asked, through `probe`, whether a marker file or a `.git` entry exists and when
/// the project's own files last changed.
///
/// A directory matches when its name is one of the rule's `names` and its parent holds one of the
/// rule's `markers`. A name alone never matches, so a `build` or `bin` folder without the marker
/// next to it is left alone. When several rules name the directory and each finds its marker
/// (`target` next to both `Cargo.toml` and `pom.xml`), the rule whose id sorts first owns it and
/// the others do not report it, so a directory is counted once. It never matches:
/// - inside another artifact of any artifact rule,
/// - inside `~/Library`, `~/Applications`, a protected location or a hidden directory,
/// - when an enclosing repository tracks files in it, or that cannot be checked,
/// - when the scan tree shows a `.git` entry inside it,
/// - when it overlaps an ignored path.
public struct ArtifactMatcher: Sendable {
    /// Days without a project change before an artifact counts as stale, unless the rule says otherwise.
    public static let defaultStaleDays = 30

    /// Entries that say nothing about work on the project.
    static let ignoredProjectEntries: Set<String> = [".git", ".DS_Store"]

    /// Folders directly under home that hold installed software, not projects.
    static let excludedTopLevel: Set<String> = ["library", "applications"]

    public let home: URL
    public let ignore: IgnoreList
    public let probe: any ArtifactProjectProbing
    public let gitCheck: any GitTrackedChecking

    public init(
        home: URL,
        ignore: IgnoreList = .empty,
        probe: any ArtifactProjectProbing = ArtifactFileSystemProbe(),
        gitCheck: any GitTrackedChecking
    ) {
        self.home = home
        self.ignore = ignore
        self.probe = probe
        self.gitCheck = gitCheck
    }

    /// Findings of `rule`: the stale artifacts first, then the fresh ones as a second finding
    /// that is never preselected. `rules` are all rules of the catalog, used to recognise
    /// artifacts of other rules. `now` is the time ages are measured against.
    public func findings(for rule: Rule, among rules: [Rule], in tree: SizeTree, now: Date) -> [Finding] {
        let all = matches(for: rule, among: rules, in: tree, now: now)
        return [
            finding(rule, all.filter(\.isStale), preselected: rule.tier == .safe, variant: "stale"),
            finding(rule, all.filter { !$0.isStale }, preselected: false, variant: "fresh"),
        ].compactMap { $0 }
    }

    /// Every artifact of `rule` in the tree, largest first.
    public func matches(for rule: Rule, among rules: [Rule], in tree: SizeTree, now: Date) -> [ArtifactMatch] {
        guard rule.detect.kind == .artifact, let start = startNode(in: tree) else { return [] }
        // Sorted by id, so the owner of a directory several rules claim does not depend on the
        // order the catalog was loaded in.
        let artifactRules = (rules.filter { $0.detect.kind == .artifact && $0.id != rule.id } + [rule]).sorted { $0.id < $1.id }
        let allNames = Set(artifactRules.flatMap { $0.detect.names ?? [] })
        let shapes = artifactRules.map(ArtifactShape.init)
        let staleDays = max(1, rule.detect.staleDays ?? Self.defaultStaleDays)
        let cutoff = now.addingTimeInterval(-TimeInterval(staleDays) * 86_400)

        var found: [ArtifactMatch] = []
        var stack = [start]
        while let directory = stack.popLast() {
            for child in directory.children where child.isDirectory {
                let name = child.url.lastPathComponent
                if allNames.contains(name), let owner = artifactRules.first(where: { claims($0, name: name, in: directory) }) {
                    // An artifact of some rule. Nothing inside it is looked at, and only the
                    // first rule that claims it reports it.
                    if owner.id == rule.id, isRemovable(child) {
                        let lastChange = probe.newestChange(
                            in: directory.url, skipping: Self.ignoredProjectEntries, artifacts: shapes)
                        // With `subpaths` only those directories inside the artifact are offered.
                        let subpaths = rule.detect.subpaths ?? []
                        let targets =
                            subpaths.isEmpty
                            ? [child]
                            : child.children.filter {
                                $0.isDirectory && subpaths.contains($0.url.lastPathComponent) && !Self.holdsGitEntry($0)
                            }
                        for target in targets {
                            found.append(
                                ArtifactMatch(
                                    item: Item(url: target.url, bytes: target.bytes, inode: target.inode, modified: target.modified),
                                    project: directory.url,
                                    lastChange: lastChange,
                                    isStale: lastChange.map { $0 <= cutoff } ?? false))
                        }
                    }
                    continue
                }
                if let relative = relative(child.url), !isExcluded(relative) {
                    stack.append(child)
                }
            }
        }
        return found.sorted { $0.item.bytes != $1.item.bytes ? $0.item.bytes > $1.item.bytes : $0.item.url.path < $1.item.url.path }
    }

    // MARK: steps

    /// Home when the tree holds it, the tree's root when that lies inside home.
    private func startNode(in tree: SizeTree) -> SizeNode? {
        if let node = tree.node(at: home) { return node }
        guard let relative = relative(tree.root.url), !isExcluded(relative), tree.root.isDirectory else { return nil }
        return tree.root
    }

    /// Whether `rule` names the directory and its parent holds one of the rule's marker files.
    /// The name alone is never enough.
    private func claims(_ rule: Rule, name: String, in parent: SizeNode) -> Bool {
        guard (rule.detect.names ?? []).contains(name) else { return false }
        let markers = (rule.detect.markers ?? []).filter(ArtifactMarker.isValid)
        let inTree = markers.contains { marker in
            parent.children.contains { ArtifactMarker.matches(marker, name: $0.url.lastPathComponent) }
        }
        if inTree { return true }
        // The scan tree leaves small files out, so disk is asked: by name for a plain marker,
        // with one listing of the directory for markers given as a suffix.
        let plain = markers.filter { ArtifactMarker.suffix(of: $0) == nil }
        if plain.contains(where: { probe.entryExists(at: parent.url.appendingPathComponent($0)) }) { return true }
        let suffixed = markers.filter { ArtifactMarker.suffix(of: $0) != nil }
        guard !suffixed.isEmpty else { return false }
        let entries = probe.entryNames(in: parent.url)
        return suffixed.contains { marker in entries.contains { ArtifactMarker.matches(marker, name: $0) } }
    }

    /// The checks that mirror what the delete engine would refuse anyway.
    private func isRemovable(_ artifact: SizeNode) -> Bool {
        guard let relative = relative(artifact.url), !relative.isEmpty else { return false }
        if ignore.ignores(artifact.url, home: home) { return false }
        if Self.holdsGitEntry(artifact) { return false }
        // Repositories around the artifact, from home down to its parent.
        var repository = home
        for depth in 0..<relative.count {
            if depth > 0 { repository = repository.appendingPathComponent(relative[depth - 1]) }
            guard probe.entryExists(at: repository.appendingPathComponent(".git")) else { continue }
            let inside = relative[depth...].joined(separator: "/")
            // An answer that cannot be had counts as tracked.
            let tracked = (try? gitCheck.containsTrackedFiles(repository: repository.path, relativePath: inside)) ?? true
            if tracked { return false }
        }
        return true
    }

    private static func holdsGitEntry(_ node: SizeNode) -> Bool {
        node.children.contains { $0.url.lastPathComponent.lowercased() == ".git" || holdsGitEntry($0) }
    }

    private func relative(_ url: URL) -> [String]? { ProjectSearchArea(home: home).relative(url) }

    private func isExcluded(_ relative: [String]) -> Bool { ProjectSearchArea(home: home).isExcluded(relative) }

    private func finding(_ rule: Rule, _ matches: [ArtifactMatch], preselected: Bool, variant: String) -> Finding? {
        let bytes = matches.reduce(0) { $0 + $1.item.bytes }
        guard bytes > 0 else { return nil }
        if let minSize = rule.minSize.flatMap(ByteSize.parse), bytes < minSize { return nil }
        return Finding(
            rule: rule, items: matches.map(\.item), bytes: bytes,
            lastUsed: matches.compactMap(\.lastChange).max(), preselected: preselected, variant: variant)
    }
}

/// Where project folders are looked for during a full scan. Shared by the matchers that walk
/// the scan tree for projects, so they leave out the same places.
struct ProjectSearchArea: Sendable {
    let home: URL

    /// Components of `url` below home. Empty for home itself, nil outside it.
    func relative(_ url: URL) -> [String]? {
        let base = home.comparablePath
        let path = url.comparablePath
        if path == base { return [] }
        let prefix = base == "/" ? "/" : base + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return path.dropFirst(prefix.count).split(separator: "/").map(String.init)
    }

    /// Whether projects are never looked for at or below this location: `~/Library`,
    /// `~/Applications`, a hidden directory at any depth, or a protected location.
    ///
    /// With `allowingHidden` a hidden directory is searched too, except a `.git` directory,
    /// which holds git's own data and never a worktree.
    func isExcluded(_ relative: [String], allowingHidden: Bool = false) -> Bool {
        guard let first = relative.first else { return false }
        if ArtifactMatcher.excludedTopLevel.contains(first.lowercased()) { return true }
        if allowingHidden {
            if relative.contains(where: { $0.lowercased() == ".git" }) { return true }
        } else if relative.contains(where: { $0.hasPrefix(".") }) {
            return true
        }
        return isProtected(relative)
    }

    /// Whether the location is, or lies inside, a protected location of the guard's denylist.
    func isProtected(_ relative: [String]) -> Bool {
        let folded = relative.map { $0.lowercased() }
        return ProtectedPaths.homeRelative.contains { folded.starts(with: $0.map { $0.lowercased() }) }
    }
}

extension RuleEngine {
    /// The artifact matcher for this engine. Git is asked through the engine's command runner.
    var artifactMatcher: ArtifactMatcher {
        ArtifactMatcher(home: home, ignore: ignore, gitCheck: GitLsFilesCheck(runner: runner))
    }

    /// The git worktree matcher for this engine. Git is asked through the engine's command runner.
    var gitWorktreeMatcher: GitWorktreeMatcher {
        GitWorktreeMatcher(
            home: home, ignore: ignore, gitCheck: GitLsFilesCheck(runner: runner), inspector: GitWorktreeCommands(runner: runner))
    }
}
