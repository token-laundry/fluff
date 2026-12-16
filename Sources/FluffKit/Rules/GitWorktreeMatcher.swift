import Foundation

/// One linked git worktree a `git-worktree` rule matched.
public struct GitWorktreeMatch: Sendable, Equatable {
    /// The worktree directory, sized from the scan tree. Its `note` says what the scan
    /// learned that the user should know before approving.
    public let item: Item
    /// The repository the worktree belongs to.
    public let mainRepository: URL
    /// Newest change among the worktree's own files, `.git` and artifact directories left out.
    public let lastChange: Date?
    /// Whether the worktree went without a change for the rule's `staleDays`.
    /// False when `lastChange` is unknown.
    public let isStale: Bool
    /// Whether the worktree holds files git ignores, which `git worktree remove` deletes
    /// for good. Nil when git could not say.
    public let hasIgnoredFiles: Bool?
    /// Whether `HEAD` is detached on a commit that no branch or tag holds, so the commit
    /// becomes unreachable when the worktree is removed. Nil when git could not say.
    public let losesCommits: Bool?
}

/// Finds linked git worktrees in a scan result.
///
/// A directory matches when its `.git` entry is a FILE whose one line is
/// `gitdir: <main>/.git/worktrees/<name>`, the main repository lies inside home, and
/// `git worktree list` of that repository lists the directory, not as its main worktree and
/// not as locked. A submodule also holds a `.git` file, but it points into `.git/modules`
/// and never matches. Candidates and sizes come from the scan tree. Disk is asked for the
/// `.git` file and for the newest change, git for the list and for two facts per worktree:
/// whether it holds ignored files and whether a detached `HEAD` is on no branch.
///
/// `~/Library`, `~/Applications` and protected locations are left out, as for project
/// artifacts. Hidden directories are searched, unlike for artifacts, since tools keep
/// worktrees in folders such as `.claude/worktrees` inside a repository. Only a `.git`
/// directory is never entered. It never matches:
/// - when it overlaps an ignored path, or its main repository does,
/// - when its main repository is in a protected location,
/// - when the scan tree shows another `.git` entry inside it,
/// - when an enclosing repository tracks files in it,
/// - when git cannot answer.
public struct GitWorktreeMatcher: Sendable {
    public let home: URL
    public let ignore: IgnoreList
    public let probe: any ArtifactProjectProbing
    public let gitCheck: any GitTrackedChecking
    public let inspector: any GitWorktreeInspecting

    public init(
        home: URL,
        ignore: IgnoreList = .empty,
        probe: any ArtifactProjectProbing = ArtifactFileSystemProbe(),
        gitCheck: any GitTrackedChecking,
        inspector: any GitWorktreeInspecting
    ) {
        self.home = home
        self.ignore = ignore
        self.probe = probe
        self.gitCheck = gitCheck
        self.inspector = inspector
    }

    /// Findings of `rule`: the stale worktrees, then the fresh ones as a second finding.
    /// Neither is ever preselected. `rules` are all rules of the catalog, used to leave
    /// artifact directories out of the age. `now` is the time ages are measured against.
    public func findings(for rule: Rule, among rules: [Rule], in tree: SizeTree, now: Date) -> [Finding] {
        let all = matches(for: rule, among: rules, in: tree, now: now)
        return [
            finding(rule, all.filter(\.isStale), variant: "stale"),
            finding(rule, all.filter { !$0.isStale }, variant: "fresh"),
        ].compactMap { $0 }
    }

    /// Every linked worktree in the tree, largest first.
    public func matches(for rule: Rule, among rules: [Rule], in tree: SizeTree, now: Date) -> [GitWorktreeMatch] {
        guard rule.detect.kind == .gitWorktree, let start = startNode(in: tree), let realHome = Self.realPath(home.path) else { return [] }
        let shapes = rules.filter { $0.detect.kind == .artifact }.map(ArtifactShape.init)
        let staleDays = max(1, rule.detect.staleDays ?? ArtifactMatcher.defaultStaleDays)
        let cutoff = now.addingTimeInterval(-TimeInterval(staleDays) * 86_400)
        var lists: [String: [GitWorktreeEntry]?] = [:]

        var found: [GitWorktreeMatch] = []
        var stack = [start]
        while let directory = stack.popLast() {
            for child in directory.children where child.isDirectory {
                guard let relative = area.relative(child.url), !area.isExcluded(relative, allowingHidden: true) else { continue }
                // A directory with a `.git` file is a worktree or a submodule. Either way
                // nothing inside it is looked at.
                guard !Self.holdsGitFile(child.url.path) else {
                    if let match = match(child, relative: relative, realHome: realHome, shapes: shapes, cutoff: cutoff, lists: &lists) {
                        found.append(match)
                    }
                    continue
                }
                stack.append(child)
            }
        }
        return found.sorted { $0.item.bytes != $1.item.bytes ? $0.item.bytes > $1.item.bytes : $0.item.url.path < $1.item.url.path }
    }

    // MARK: steps

    private var area: ProjectSearchArea { ProjectSearchArea(home: home) }

    /// Home when the tree holds it, the tree's root when that lies inside home.
    private func startNode(in tree: SizeTree) -> SizeNode? {
        if let node = tree.node(at: home) { return node }
        guard let relative = area.relative(tree.root.url), !area.isExcluded(relative, allowingHidden: true), tree.root.isDirectory else { return nil }
        return tree.root
    }

    private static func holdsGitFile(_ directory: String) -> Bool {
        (try? PathResolver.probe(directory + "/.git", name: ".git"))?.kind == .file
    }

    private func match(
        _ node: SizeNode, relative: [String], realHome: String, shapes: [ArtifactShape], cutoff: Date,
        lists: inout [String: [GitWorktreeEntry]?]
    ) -> GitWorktreeMatch? {
        guard !ignore.ignores(node.url, home: home), !Self.holdsNestedGitEntry(node),
            let real = Self.realPath(node.url.path), let link = GitWorktreeLink.read(worktree: real)
        else { return nil }

        // The main repository: inside home, not protected, not ignored.
        let main = link.mainRepository
        guard main.hasPrefix(realHome + "/") else { return nil }
        let mainRelative = main.dropFirst(realHome.count + 1).split(separator: "/").map(String.init)
        var mainURL = home
        for component in mainRelative { mainURL.appendPathComponent(component) }
        guard !area.isProtected(mainRelative), !mainRelative.contains(where: { $0.lowercased() == ".git" }),
            !ignore.ignores(mainURL, home: home)
        else { return nil }

        // Repositories around the worktree, from home down to its parent. An answer that
        // cannot be had counts as tracked.
        var repository = home
        for depth in 0..<relative.count {
            if depth > 0 { repository = repository.appendingPathComponent(relative[depth - 1]) }
            guard probe.entryExists(at: repository.appendingPathComponent(".git")) else { continue }
            let inside = relative[depth...].joined(separator: "/")
            let tracked = (try? gitCheck.containsTrackedFiles(repository: repository.path, relativePath: inside)) ?? true
            if tracked { return nil }
        }

        // Git's own list: there, not the main worktree, not locked.
        if lists[main] == nil { lists[main] = .some(try? inspector.list(mainRepository: main)) }
        guard let entries = lists[main] ?? nil, let first = entries.first, !first.isBare, Self.realPath(first.path) == main,
            let index = entries.firstIndex(where: { Self.realPath($0.path) == real }), index > 0, !entries[index].isLocked
        else { return nil }
        let entry = entries[index]

        let lastChange = probe.newestChange(in: node.url, skipping: ArtifactMatcher.ignoredProjectEntries, artifacts: shapes)
        let hasIgnoredFiles = try? inspector.hasIgnoredFiles(worktree: real)
        var losesCommits: Bool? = false
        if entry.isDetached {
            losesCommits = entry.head.flatMap { head in (try? inspector.isReachable(commit: head, mainRepository: main)).map { !$0 } }
        }
        return GitWorktreeMatch(
            item: Item(
                url: node.url, bytes: node.bytes, inode: node.inode, modified: node.modified,
                note: Self.note(hasIgnoredFiles: hasIgnoredFiles, losesCommits: losesCommits)),
            mainRepository: mainURL,
            lastChange: lastChange,
            isStale: lastChange.map { $0 <= cutoff } ?? false,
            hasIgnoredFiles: hasIgnoredFiles,
            losesCommits: losesCommits)
    }

    /// What the user should know about one worktree before approving. Nil when git found
    /// neither ignored files nor a commit that would be lost.
    static func note(hasIgnoredFiles: Bool?, losesCommits: Bool?) -> String? {
        var parts: [String] = []
        switch hasIgnoredFiles {
        case true?: parts.append("Holds ignored files, which git deletes for good.")
        case nil: parts.append("Could not be checked for ignored files.")
        case false?: break
        }
        switch losesCommits {
        case true?: parts.append("HEAD is detached on a commit that is on no branch or tag, so it becomes unreachable.")
        case nil: parts.append("HEAD is detached and could not be checked against the branches.")
        case false?: break
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Whether the scan tree shows a `.git` entry below the worktree's own top level entry.
    private static func holdsNestedGitEntry(_ node: SizeNode) -> Bool {
        node.children.contains { child in
            child.children.contains { $0.url.lastPathComponent.lowercased() == ".git" } || holdsNestedGitEntry(child)
        }
    }

    /// The path with every symlink resolved. Nil when it does not exist.
    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func finding(_ rule: Rule, _ matches: [GitWorktreeMatch], variant: String) -> Finding? {
        let bytes = matches.reduce(0) { $0 + $1.item.bytes }
        guard bytes > 0 else { return nil }
        if let minSize = rule.minSize.flatMap(ByteSize.parse), bytes < minSize { return nil }
        return Finding(
            rule: rule, items: matches.map(\.item), bytes: bytes,
            lastUsed: matches.compactMap(\.lastChange).max(), preselected: false, variant: variant)
    }
}
