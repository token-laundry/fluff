import Foundation

/// A linked git worktree the guard verified, with the repository it belongs to. Both are real
/// paths, and they are the only input of the `git worktree remove` argument list.
public struct VerifiedWorktree: Sendable, Equatable {
    /// The worktree, with every symlink above it resolved.
    public let path: String
    /// The directory that holds the `.git` directory the worktree's `.git` file points into.
    public let mainRepository: String

    public init(path: String, mainRepository: String) {
        self.path = path
        self.mainRepository = mainRepository
    }
}

/// The guard's answer for a `git-worktree` action.
public enum GuardWorktreeDecision: Sendable, Equatable {
    case allowed(VerifiedWorktree)
    /// The worktree must not be touched. `detail` is for logs and never for matching.
    case refused(RefusalReason, detail: String)
}

/// The checks for the `git-worktree` removal kind.
///
/// Every other removal kind refuses a directory that holds a `.git` entry. This kind is the
/// one exception, and it is narrow: the directory must be a linked worktree of a repository
/// inside home, and it is never deleted or trashed by Fluff. The only thing that may follow
/// an `allowed` here is `git worktree remove` without `--force`, run by the executor.
extension Guard {
    /// Whether the rule is, in any part, about git worktrees.
    static func isWorktreeRule(_ rule: Rule) -> Bool {
        rule.detect.kind == .gitWorktree || rule.remove.kind == .gitWorktree || rule.remove.fallback == .gitWorktree
    }

    /// Checks one approved `git-worktree` action against the loaded catalog.
    /// `catalog` is `nil` when the rule catalog or the ignore list could not be loaded.
    public func checkWorktree(_ action: CleanAction, catalog: [Rule]?) -> GuardWorktreeDecision {
        guard let catalog else {
            return .refused(.catalogUnavailable, detail: "rule catalog is not loaded")
        }
        let matching = catalog.filter { $0.id == action.ruleID }
        guard matching.count == 1, let rule = matching.first else {
            return .refused(.catalogUnavailable, detail: "rule is missing from the catalog or not unique")
        }
        return checkWorktree(action, rule: rule)
    }

    func checkWorktree(_ action: CleanAction, rule: Rule) -> GuardWorktreeDecision {
        // The rule must be the complete shape the validator accepts, and the action must use it.
        guard action.method == .gitWorktree, rule.detect.kind == .gitWorktree, rule.remove.kind == .gitWorktree,
            rule.remove.fallback == nil, rule.remove.command == nil, rule.tier == .review, rule.dataLoss != nil
        else {
            return .refused(.outsideRuleRoot, detail: "a git worktree is only removed by a git-worktree rule, and such a rule removes nothing else")
        }
        guard case .path(let url, let inode) = action.target, url.isFileURL else {
            return .refused(.outsideRuleRoot, detail: "a git-worktree action needs a path")
        }
        do throws(GuardRefusal) {
            return .allowed(try verifyWorktree(GuardTarget(path: url.path(percentEncoded: false), inode: inode, kind: .directory), rule: rule))
        } catch {
            return .refused(error.reason, detail: error.detail)
        }
    }

    private func verifyWorktree(_ target: GuardTarget, rule: Rule) throws(GuardRefusal) -> VerifiedWorktree {
        // Inside home, reached without a symlink, and not a symlink itself.
        let location = try locate(target)
        let located = location.located
        let item = location.item
        guard !located.crossedSymlink, item.kind != .symlink else {
            throw GuardRefusal(.symlinkEscape, "a worktree behind a symlink is not removed")
        }
        try refuseIfDenylisted(location.place, homePath: location.homeResolved.path)

        // Identity recorded by the scan.
        guard let expected = target.inode, expected == item.identity.inode else {
            throw GuardRefusal(.identityChanged, "inode is missing or differs from the scan")
        }
        guard item.kind == .directory else {
            throw GuardRefusal(.identityChanged, "the worktree is not a directory")
        }

        // The `.git` entry is a file that points into `<main>/.git/worktrees/`.
        guard let link = GitWorktreeLink.read(worktree: located.path) else {
            throw GuardRefusal(.outsideRuleRoot, "the .git entry is not a file that points into a repository's .git/worktrees")
        }
        let main = ResolvedPath(entries: link.mainEntries, crossedSymlink: false)
        guard let mainPlace = Self.belowHome(main, home: location.homeEntry.identity), let mainIdentity = link.mainEntries.last?.identity
        else {
            throw GuardRefusal(.outsideHome, "the main repository is not inside the home directory")
        }
        // Removing the worktree also removes its record inside the main repository.
        try refuseIfDenylisted(mainPlace, homePath: location.homeResolved.path)

        // No repository inside the worktree: no submodule, no clone that git would delete as
        // an ignored folder. The worktree's own `.git` file is the one entry that may be there.
        let nested = try Self.orRefuse(.containsGitTrackedFiles, "the worktree could not be searched for repositories") {
            try Self.holdsNestedGitEntry(worktree: located.path)
        }
        guard !nested else {
            throw GuardRefusal(.containsGitTrackedFiles, "the worktree contains another .git entry")
        }

        try refuseIfTrackedByEnclosingRepository(located, place: location.place)
        try refuseIfOwnerRunning(location.place, rule: rule)

        // Git has the last word: listed by the main repository, not its main worktree, not locked.
        let entries = try Self.orRefuse(.outsideRuleRoot, "git could not list the worktrees of the main repository") {
            try worktrees.list(mainRepository: link.mainRepository)
        }
        guard let first = entries.first, !first.isBare, Self.identity(of: first.path) == mainIdentity else {
            throw GuardRefusal(.outsideRuleRoot, "git does not report the main repository as its main worktree")
        }
        guard let index = entries.firstIndex(where: { Self.identity(of: $0.path) == item.identity }) else {
            throw GuardRefusal(.outsideRuleRoot, "git does not list this worktree")
        }
        guard index > 0 else {
            throw GuardRefusal(.outsideRuleRoot, "this is the main worktree of its repository")
        }
        guard !entries[index].isLocked else {
            throw GuardRefusal(.outsideRuleRoot, "the worktree is locked")
        }
        return VerifiedWorktree(path: located.path, mainRepository: link.mainRepository)
    }

    /// Device and inode of what `path` names, symlinks followed. Nil when it cannot be found.
    static func identity(of path: String) -> FileIdentity? {
        guard path.hasPrefix("/") else { return nil }
        return (try? PathResolver.resolve(path, followFinal: true, marker: nil))?.entries.last?.identity
    }

    /// Whether anything in the worktree is called `.git`, apart from the `.git` entry at its
    /// top. Letter case is ignored. Throws when a directory cannot be read.
    static func holdsNestedGitEntry(worktree: String) throws -> Bool {
        for child in try FileManager.default.contentsOfDirectory(atPath: worktree) {
            if child == ".git" { continue }
            if child.lowercased() == ".git" { return true }
            let childPath = worktree + "/" + child
            if try PathResolver.probe(childPath, name: child).kind == .directory,
                try PathResolver.containsEntry(named: ".git", under: childPath)
            {
                return true
            }
        }
        return false
    }
}
