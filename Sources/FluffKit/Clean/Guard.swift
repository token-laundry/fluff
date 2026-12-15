import Foundation

/// Decides whether a path may ever be removed. Everything destructive asks here first.
///
/// The guard only reads: `lstat`, `readlink`, directory listings and the injected checks.
/// No function in this module deletes, moves or writes anything.
///
/// Whenever something cannot be verified, the answer is a refusal.
public struct Guard: Sendable {
    let home: String
    let denylist: GuardDenylist
    let runningApps: RunningAppsProvider
    let gitCheck: any GitTrackedChecking
    let worktrees: any GitWorktreeInspecting
    let rulesSafeWhileRunning: Set<String>
    let caseSensitive: Bool

    /// - Parameters:
    ///   - home: The user's home directory. Nothing outside it is ever allowed.
    ///   - denylist: Protected locations, relative to `home`.
    ///   - runningApps: Lists running applications.
    ///   - gitCheck: Answers whether a repository tracks files below a path.
    ///   - worktrees: Lists the worktrees of a repository, for the `git-worktree` removal kind.
    ///   - rulesSafeWhileRunning: Ids of rules that may clean app data while the app runs.
    ///   - caseSensitive: How rule roots are compared. `nil` asks the volume that holds `home`.
    ///     The denylist always ignores letter case.
    public init(
        home: URL,
        denylist: GuardDenylist = .standard,
        runningApps: @escaping RunningAppsProvider,
        gitCheck: any GitTrackedChecking,
        worktrees: any GitWorktreeInspecting = GitWorktreeCommands(),
        rulesSafeWhileRunning: Set<String> = [],
        caseSensitive: Bool? = nil
    ) {
        let homePath = home.path(percentEncoded: false)
        self.home = homePath
        self.denylist = denylist
        self.runningApps = runningApps
        self.gitCheck = gitCheck
        self.worktrees = worktrees
        self.rulesSafeWhileRunning = rulesSafeWhileRunning
        self.caseSensitive = caseSensitive ?? (pathconf(homePath, _PC_CASE_SENSITIVE) != 0)
    }

    // MARK: - Entry points

    /// Checks one approved action against the loaded catalog.
    /// `catalog` is `nil` when the rule catalog or the ignore list could not be loaded.
    public func check(_ action: CleanAction, catalog: [Rule]?) -> GuardDecision {
        guard let catalog else {
            return .refused(.catalogUnavailable, detail: "rule catalog is not loaded")
        }
        let matching = catalog.filter { $0.id == action.ruleID }
        guard matching.count == 1, let rule = matching.first else {
            return .refused(.catalogUnavailable, detail: "rule is missing from the catalog or not unique")
        }
        // A linked git worktree has its own checks and its own removal. Nothing else may act
        // on one, and this kind may act on nothing else.
        if action.method == .gitWorktree || Self.isWorktreeRule(rule) {
            switch checkWorktree(action, rule: rule) {
            case .allowed(let verified): return .allowed(resolvedPath: verified.path)
            case .refused(let reason, let detail): return .refused(reason, detail: detail)
            }
        }
        switch action.target {
        case .command(let arguments):
            guard action.method == .command, rule.remove.kind == .command,
                let declared = rule.remove.command, !declared.isEmpty, declared == arguments
            else {
                return .refused(.outsideRuleRoot, detail: "command is not the one the rule declares")
            }
            return .allowed(resolvedPath: nil)
        case .path(let url, let inode):
            guard action.method != .command,
                action.method == rule.remove.kind || action.method == rule.remove.fallback
            else {
                return .refused(.outsideRuleRoot, detail: "removal method is not one the rule declares")
            }
            guard url.isFileURL else {
                return .refused(.outsideHome, detail: "target is not a file URL")
            }
            return check(GuardTarget(path: url.path(percentEncoded: false), inode: inode), rule: rule)
        }
    }

    /// Checks one path against one rule, for the `delete` and `trash` methods. A
    /// `git-worktree` rule is refused here: its targets hold a `.git` entry and are only
    /// ever removed by git, after `checkWorktree`.
    public func check(_ target: GuardTarget, rule: Rule) -> GuardDecision {
        guard !Self.isWorktreeRule(rule) else {
            return .refused(.outsideRuleRoot, detail: "a git worktree is only removed by git")
        }
        do throws(GuardRefusal) {
            return .allowed(resolvedPath: try verify(target, rule: rule))
        } catch {
            return .refused(error.reason, detail: error.detail)
        }
    }

    // MARK: - Checks, in order

    /// Where a target really is: home, the target's real path and the part of it below home.
    struct Location {
        let homeResolved: ResolvedPath
        let homeEntry: PathEntry
        let located: ResolvedPath
        let place: Place
        /// The target itself, the last entry of `located`.
        var item: PathEntry { located.entries[located.entries.count - 1] }
    }

    /// Resolves home and the target, and refuses a target that is not inside home.
    func locate(_ target: GuardTarget) throws(GuardRefusal) -> Location {
        // Home.
        let homeResolved = try Self.orRefuse(.outsideHome, "home directory cannot be resolved") {
            try PathResolver.resolve(home, followFinal: true, marker: nil)
        }
        guard let homeEntry = homeResolved.entries.last, homeEntry.kind == .directory else {
            throw GuardRefusal(.outsideHome, "home is not a directory below the filesystem root")
        }

        // Real location of the target. The last component is not followed.
        guard target.path.hasPrefix("/"), !target.path.utf8.contains(0) else {
            throw GuardRefusal(.outsideHome, "target path is empty, relative or malformed")
        }
        let located: ResolvedPath
        do {
            located = try PathResolver.resolve(target.path, followFinal: false, marker: homeEntry.identity)
        } catch PathError.tooManySymlinks {
            throw GuardRefusal(.symlinkEscape, "too many symlinks in the target path")
        } catch {
            throw GuardRefusal(.identityChanged, "target cannot be found")
        }
        guard let place = Self.belowHome(located, home: homeEntry.identity) else {
            throw GuardRefusal(
                located.crossedSymlink ? .symlinkEscape : .outsideHome,
                "resolved path is not inside the home directory"
            )
        }
        return Location(homeResolved: homeResolved, homeEntry: homeEntry, located: located, place: place)
    }

    private func verify(_ target: GuardTarget, rule: Rule) throws(GuardRefusal) -> String {
        let location = try locate(target)
        let homeResolved = location.homeResolved
        let homeEntry = location.homeEntry
        let located = location.located
        let place = location.place
        let item = location.item

        // Denylist, then the rule's own roots.
        try refuseIfDenylisted(place, homePath: homeResolved.path)
        let parentPath = PathResolver.path(of: located.entries.dropLast())
        guard covers(rule, relative: place.names, parentPath: parentPath) else {
            throw GuardRefusal(
                located.crossedSymlink ? .symlinkEscape : .outsideRuleRoot,
                "resolved path is not inside a root declared by the rule"
            )
        }

        // A target that is itself a symlink must point back into the rule's roots.
        if item.kind == .symlink {
            let destination = try Self.orRefuse(.symlinkEscape, "symlink destination cannot be resolved") {
                try PathResolver.resolve(located.path, followFinal: true, marker: nil)
            }
            guard let destinationPlace = Self.belowHome(destination, home: homeEntry.identity) else {
                throw GuardRefusal(.symlinkEscape, "symlink leads outside the home directory")
            }
            try refuseIfDenylisted(destinationPlace, homePath: homeResolved.path)
            let destinationParent = PathResolver.path(of: destination.entries.dropLast())
            guard covers(rule, relative: destinationPlace.names, parentPath: destinationParent) else {
                throw GuardRefusal(.symlinkEscape, "symlink leads outside the rule root")
            }
        }

        // Identity recorded by the scan.
        guard let expected = target.inode, expected == item.identity.inode else {
            throw GuardRefusal(.identityChanged, "inode is missing or differs from the scan")
        }
        guard item.kind != .other, target.kind == nil || target.kind == item.kind else {
            throw GuardRefusal(.identityChanged, "file kind differs from the scan or is not supported")
        }

        // Repositories inside the target.
        if item.kind == .directory {
            let nested = try Self.orRefuse(.containsGitTrackedFiles, "target could not be searched for repositories") {
                try PathResolver.containsEntry(named: ".git", under: located.path)
            }
            guard !nested else {
                throw GuardRefusal(.containsGitTrackedFiles, "target contains a .git entry")
            }
        }

        try refuseIfTrackedByEnclosingRepository(located, place: place)
        try refuseIfOwnerRunning(place, rule: rule)
        return located.path
    }

    /// Repositories around the target, from home down to the target's parent.
    func refuseIfTrackedByEnclosingRepository(_ located: ResolvedPath, place: Place) throws(GuardRefusal) {
        let homeIndex = located.entries.count - place.names.count - 1
        for depth in homeIndex..<(located.entries.count - 1) {
            let repository = PathResolver.path(of: located.entries[...depth])
            guard (try? PathResolver.probe(repository + "/.git", name: ".git")) != nil else { continue }
            let inside = located.entries[(depth + 1)...].map(\.name).joined(separator: "/")
            let tracked = try Self.orRefuse(.containsGitTrackedFiles, "git check could not be completed") {
                try gitCheck.containsTrackedFiles(repository: repository, relativePath: inside)
            }
            guard !tracked else {
                throw GuardRefusal(.containsGitTrackedFiles, "an enclosing repository tracks files here")
            }
        }
    }

    /// The application that owns the data must not be running.
    func refuseIfOwnerRunning(_ place: Place, rule: Rule) throws(GuardRefusal) {
        let owners = AppOwnership.ownerTokens(place.names)
        if !owners.isEmpty, !rulesSafeWhileRunning.contains(rule.id) {
            let apps = try Self.orRefuse(.owningAppRunning, "running applications could not be listed") {
                try runningApps()
            }
            guard !apps.contains(where: { AppOwnership.owns($0, tokens: owners) }) else {
                throw GuardRefusal(.owningAppRunning, "the application that owns this data is running")
            }
        }
    }

    // MARK: - Helpers

    /// The part of a resolved path strictly below home: names and identities.
    struct Place {
        let names: [String]
        let identities: Set<FileIdentity>
        /// Identity of the target itself, the last entry.
        let target: FileIdentity
    }

    /// Home is recognised by identity, so letter case and firmlink spellings do not matter.
    /// Returns `nil` for home itself and for anything outside it.
    static func belowHome(_ resolved: ResolvedPath, home: FileIdentity) -> Place? {
        guard let index = resolved.entries.lastIndex(where: { $0.identity == home }),
            index < resolved.entries.count - 1
        else { return nil }
        let below = resolved.entries[(index + 1)...]
        guard let target = below.last?.identity else { return nil }
        return Place(names: below.map(\.name), identities: Set(below.map(\.identity)), target: target)
    }

    static func orRefuse<T>(_ reason: RefusalReason, _ detail: String, _ body: () throws -> T) throws(GuardRefusal) -> T {
        do {
            return try body()
        } catch {
            throw GuardRefusal(reason, detail)
        }
    }

    func refuseIfDenylisted(_ place: Place, homePath: String) throws(GuardRefusal) {
        let names = place.names.map { $0.lowercased() }
        let protectedNames = denylist.componentNames.map { $0.lowercased() }
        guard !names.contains(where: { protectedNames.contains($0) }) else {
            throw GuardRefusal(.denylisted, "path goes through a protected name")
        }
        let joined = names.joined(separator: "/")
        guard !denylist.exact.contains(where: { Self.normalized($0) == joined }) else {
            throw GuardRefusal(.denylisted, "directory itself is protected")
        }
        for subtree in denylist.subtrees {
            let protected = PathResolver.components(subtree.lowercased())
            guard !names.starts(with: protected), !protected.starts(with: names) else {
                throw GuardRefusal(.denylisted, "path is inside or contains a protected location")
            }
            // Same test by identity, for protected locations reached under another name.
            // The target is inside the protected directory when that directory is one of the
            // target's own path entries, and contains it when the target is one of the protected
            // directory's path entries. Ancestors the two merely share, such as `Library` for
            // `Library/Keychains` and `Library/Caches/x`, say nothing.
            guard let real = try? PathResolver.resolve(homePath + "/" + subtree, followFinal: true, marker: nil),
                let protectedIdentity = real.entries.last?.identity
            else { continue }
            guard !place.identities.contains(protectedIdentity),
                !real.entries.contains(where: { $0.identity == place.target })
            else {
                throw GuardRefusal(.denylisted, "path is inside or contains a protected location")
            }
        }
    }

    static func normalized(_ relative: String) -> String {
        PathResolver.components(relative.lowercased()).joined(separator: "/")
    }

    // MARK: - Rule roots

    /// Directories under `~/Library` that hold per-application data.
    static let appDataDirectories = [
        "application support", "caches", "containers", "group containers", "preferences",
        "logs", "saved application state", "httpstorages", "webkit",
    ]

    /// Whether the rule declares a root that holds the path. `relative` is below home.
    func covers(_ rule: Rule, relative: [String], parentPath: String) -> Bool {
        let name = relative[relative.count - 1]
        switch rule.detect.kind {
        case .paths:
            return (rule.detect.paths ?? []).contains { matches(pattern: $0, relative: relative) }
        case .downloads:
            let extensions = (rule.detect.extensions ?? []).map { fold($0.hasPrefix(".") ? String($0.dropFirst()) : $0) }
            let parts = name.split(separator: ".", omittingEmptySubsequences: false)
            return relative.count == 2 && fold(relative[0]) == fold("Downloads")
                && parts.count > 1 && extensions.contains(fold(String(parts[parts.count - 1])))
        case .artifact:
            let markers = (rule.detect.markers ?? []).filter { !$0.contains("/") && !$0.isEmpty }
            let subpaths = (rule.detect.subpaths ?? []).filter { !$0.contains("/") && !$0.isEmpty }
            // With `subpaths` the target is a named directory inside the artifact, and the
            // artifact itself is not a root. The marker sits next to the artifact either way.
            var artifactName = name
            var projectPath = parentPath
            if !subpaths.isEmpty {
                guard relative.count >= 2, subpaths.contains(name) else { return false }
                artifactName = relative[relative.count - 2]
                projectPath = (parentPath as NSString).deletingLastPathComponent
            }
            return (rule.detect.names ?? []).contains(artifactName)
                && (markers.isEmpty || Self.holdsMarker(markers, in: projectPath))
        case .orphan:
            return relative.count == 3 && fold(relative[0]) == fold("Library")
                && Self.appDataDirectories.contains(relative[1].lowercased())
        case .command, .gitWorktree:
            // A worktree is not a root of the path checks. `checkWorktree` verifies it.
            return false
        }
    }

    /// Whether the directory holds an entry that satisfies one of the markers: a plain name is
    /// looked up, a `*suffix` marker is compared with the names in the directory.
    static func holdsMarker(_ markers: [String], in directory: String) -> Bool {
        let plain = markers.filter { ArtifactMarker.suffix(of: $0) == nil }
        if plain.contains(where: { (try? PathResolver.probe(directory + "/" + $0, name: $0)) != nil }) { return true }
        let suffixed = markers.filter { ArtifactMarker.suffix(of: $0) != nil }
        guard !suffixed.isEmpty, let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return false }
        return suffixed.contains { marker in entries.contains { ArtifactMarker.matches(marker, name: $0) } }
    }

    /// A pattern is `~/` plus components. Each component is matched with `fnmatch` against
    /// the path component at the same depth. Anything at or below a match is inside the root.
    /// The first component must be literal, so no pattern can cover every folder in home.
    func matches(pattern: String, relative: [String]) -> Bool {
        guard pattern.hasPrefix("~/") else { return false }
        let parts = pattern.dropFirst(2).split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let first = parts.first, !parts.contains("."), !parts.contains(".."),
            !first.contains(where: { "*?[".contains($0) }), relative.count >= parts.count
        else { return false }
        // FNM_PERIOD as in the matcher: `*` does not reach a dotfile, so the last check is
        // never looser than the search that produced the finding.
        let flags = FNM_PERIOD | (caseSensitive ? 0 : FNM_CASEFOLD)
        return zip(parts, relative).allSatisfy { part, name in
            fnmatch(part.precomposedStringWithCanonicalMapping, name.precomposedStringWithCanonicalMapping, flags) == 0
        }
    }

    private func fold(_ text: String) -> String {
        caseSensitive ? text : text.lowercased()
    }
}

/// Works out which application a path under `~/Library` belongs to.
enum AppOwnership {
    /// Folders under `~/Library` whose children are named after a developer tool, such as
    /// `Developer/Xcode`. They count for ownership only, not as app data an orphan rule may cover.
    static let developerToolDirectories = ["developer"]

    /// The components that may name the owner: the one or two below an app data directory.
    /// Empty when the path is not app data.
    static func ownerTokens(_ relative: [String]) -> [String] {
        guard relative.count >= 3, relative[0].lowercased() == "library",
            Guard.appDataDirectories.contains(relative[1].lowercased())
                || developerToolDirectories.contains(relative[1].lowercased())
        else { return [] }
        return relative[2..<min(4, relative.count)].map { $0.lowercased() }
    }

    /// True when a token is the app's bundle id, extends it (`<id>.savedState`, `group.<id>`),
    /// equals the last part of the bundle id, or equals the app's name.
    static func owns(_ app: RunningApp, tokens: [String]) -> Bool {
        let bundleID = (app.bundleID ?? "").lowercased()
        let name = (app.name ?? "").lowercased()
        let short = bundleID.split(separator: ".").last.map(String.init) ?? ""
        let byName = !name.isEmpty && (tokens.contains(name) || tokens.joined(separator: " ") == name)
        let byBundleID = !bundleID.isEmpty && tokens.contains { token in
            token == bundleID || token.hasPrefix(bundleID + ".") || token.hasSuffix("." + bundleID) || token == short
        }
        return byName || byBundleID
    }
}
