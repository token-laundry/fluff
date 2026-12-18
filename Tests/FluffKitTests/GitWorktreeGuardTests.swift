import Foundation
import Testing

@testable import FluffKit

/// The guard for the `git-worktree` removal kind: it allows exactly one shape and refuses
/// everything around it. Repositories are built by hand in a temporary directory.
@Suite struct GitWorktreeGuardTests {
    private func write(_ text: String, to path: String) throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    // MARK: - Allowed

    @Test func allowsALinkedWorktreeAndReturnsBothVerifiedPaths() throws {
        let w = try WorktreeFixture()
        let (main, worktree) = try w.standard()

        let decision = w.decide(worktree)

        #expect(decision == .allowed(VerifiedWorktree(path: w.real("work/app-feature"), mainRepository: main)))
        #expect(w.git.listCalls == [main])
        // The general entry point gives the same answer, with the worktree as the resolved path.
        let general = w.makeGuard().check(w.action(worktree), catalog: [WorktreeFixture.rule])
        #expect(general == .allowed(resolvedPath: w.real("work/app-feature")))
    }

    @Test func allowsAWorktreeInsideItsRepositoryAndARelativeLink() throws {
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        let inside = try w.worktree(at: w.f.h("work/app/trees/one"), of: main, name: "one")
        #expect(w.decide(inside).verified?.mainRepository == main)

        // Git writes this form with `worktree.useRelativePaths`.
        let relative = try w.worktree(at: w.f.h("work/app-two"), of: main, name: "two")
        try write("gitdir: ../app/.git/worktrees/two\n", to: relative + "/.git")
        #expect(w.decide(relative).verified?.mainRepository == main)
    }

    @Test func checkingChangesNothing() throws {
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        let before = try FileManager.default.subpathsOfDirectory(atPath: w.f.base).sorted()
        #expect(w.decide(worktree).verified != nil)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: w.f.base).sorted() == before)
    }

    // MARK: - Refused: where it is

    @Test func refusesAWorktreeOutsideHome() throws {
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        let outside = try w.worktree(at: w.f.o("app-feature"), of: main)
        #expect(w.decide(outside).reason == .outsideHome)
    }

    @Test func refusesAWorktreeInAProtectedLocation() throws {
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        for location in ["Documents/app-feature", "Desktop/x/app-feature", "Library/CloudStorage/drive/app-feature"] {
            let worktree = try w.worktree(at: w.f.h(location), of: main, name: UUID().uuidString)
            #expect(w.decide(worktree).reason == .denylisted, "\(location)")
        }
    }

    @Test func refusesAWorktreeBehindASymlink() throws {
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        try w.f.link(w.f.h("shortcut"), to: w.f.h("work"))
        let through = w.decide(w.f.h("shortcut/app-feature"))
        #expect(through.reason == .symlinkEscape)

        // A symlink that names the worktree is not the worktree.
        try w.f.link(w.f.h("work/alias"), to: worktree)
        #expect(w.decide(w.f.h("work/alias")).reason == .symlinkEscape)
    }

    @Test func refusesAnotherInodeThanTheScanSaw() throws {
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        let inode = try #require(w.f.inode(worktree))
        #expect(w.decide(worktree, inode: .some(inode &+ 1)).reason == .identityChanged)
        #expect(w.decide(worktree, inode: .some(nil)).reason == .identityChanged)
        #expect(w.decide(w.f.h("work/missing")).reason == .identityChanged)
    }

    // MARK: - Refused: the .git entry

    @Test func refusesEveryGitEntryThatIsNotAWorktreeLink() throws {
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        try w.f.dir(main + "/.git/modules/lib")
        let cases: [(String, (String) throws -> Void)] = [
            ("a .git directory, as in a main worktree or a clone", { path in
                try FileManager.default.removeItem(atPath: path + "/.git")
                try w.f.dir(path + "/.git")
            }),
            ("no .git entry at all", { path in try FileManager.default.removeItem(atPath: path + "/.git") }),
            ("a submodule, which points into .git/modules", { path in
                try self.write("gitdir: \(main)/.git/modules/lib\n", to: path + "/.git")
            }),
            ("a relative submodule link", { path in try self.write("gitdir: ../app/.git/modules/lib\n", to: path + "/.git") }),
            ("a link to a record that does not exist", { path in
                try self.write("gitdir: \(main)/.git/worktrees/gone\n", to: path + "/.git")
            }),
            ("a link to the .git directory itself", { path in try self.write("gitdir: \(main)/.git\n", to: path + "/.git") }),
            ("a link one level too deep", { path in
                try w.f.dir(main + "/.git/worktrees/wt/deeper")
                try self.write("gitdir: \(main)/.git/worktrees/wt/deeper\n", to: path + "/.git")
            }),
            ("a second line", { path in try self.write("gitdir: \(main)/.git/worktrees/wt\nextra\n", to: path + "/.git") }),
            ("another key", { path in try self.write("worktree: \(main)/.git/worktrees/wt\n", to: path + "/.git") }),
            ("an empty file", { path in try self.write("", to: path + "/.git") }),
            ("a file too long to be a link", { path in
                try self.write("gitdir: \(main)/.git/worktrees/wt" + String(repeating: " ", count: 5000), to: path + "/.git")
            }),
            ("a symlink in place of the file", { path in
                try self.write("gitdir: \(main)/.git/worktrees/wt\n", to: path + "/link-target")
                try FileManager.default.removeItem(atPath: path + "/.git")
                try FileManager.default.createSymbolicLink(atPath: path + "/.git", withDestinationPath: "link-target")
            }),
        ]
        for (index, (name, change)) in cases.enumerated() {
            let worktree = try w.worktree(at: w.f.h("work/case-\(index)"), of: main)
            #expect(w.decide(worktree).verified != nil, "\(name): the fixture must start out valid")
            try change(worktree)
            let decision = w.decide(worktree)
            #expect(decision.reason == .outsideRuleRoot, "\(name): got \(decision)")
            #expect(decision.detail.contains(".git entry"), "\(name): got \(decision)")
        }
    }

    @Test func refusesAMainRepositoryWhoseGitEntryIsNotADirectory() throws {
        // A worktree of a submodule or of another worktree: the record does not lie in a real .git directory.
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        let worktree = try w.worktree(at: w.f.h("work/app-feature"), of: main)
        try w.f.dir(w.f.h("store/worktrees/wt"))
        try FileManager.default.removeItem(atPath: main + "/.git")
        try w.f.link(main + "/.git", to: w.f.h("store"))
        #expect(w.decide(worktree).reason == .outsideRuleRoot)
    }

    // MARK: - Refused: the main repository

    @Test func refusesAMainRepositoryOutsideHomeOrInAProtectedLocation() throws {
        let w = try WorktreeFixture()
        let outside = try w.repo(at: w.f.o("app"))
        let first = try w.worktree(at: w.f.h("work/one"), of: outside, name: "one")
        #expect(w.decide(first).reason == .outsideHome)
        #expect(w.git.listCalls.isEmpty, "git is not asked about a repository outside home")

        let protected = try w.repo(at: w.f.h("Documents/app"))
        let second = try w.worktree(at: w.f.h("work/two"), of: protected, name: "two")
        #expect(w.decide(second).reason == .denylisted)

        // Home itself as the repository is not below home.
        try w.f.dir(w.f.h(".git/worktrees/three"))
        let third = try w.worktree(at: w.f.h("work/three"), of: w.f.realHome, name: "three", listed: false)
        #expect(w.decide(third).reason == .outsideHome)
    }

    // MARK: - Refused: what git says

    @Test func refusesWhatGitDoesNotListAsAnUnlockedLinkedWorktree() throws {
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))

        let unlisted = try w.worktree(at: w.f.h("work/unlisted"), of: main, name: "unlisted", listed: false)
        #expect(w.decide(unlisted).detail == "git does not list this worktree")

        let locked = try w.worktree(at: w.f.h("work/locked"), of: main, name: "locked", locked: true)
        #expect(w.decide(locked).detail == "the worktree is locked")
        #expect(w.decide(locked).reason == .outsideRuleRoot)

        // The list does not start with the repository the link names.
        let own = try w.repo(at: w.f.h("work/own"))
        try FileManager.default.removeItem(atPath: own + "/.git")
        let store = try w.repo(at: w.f.h("work/store"))
        try w.worktree(at: own, of: store, name: "own", listed: false)
        w.git.lists[store] = [GitWorktreeEntry(path: own, head: "a1", branch: "refs/heads/main")]
        #expect(w.decide(own).reason == .outsideRuleRoot)

        let other = try w.repo(at: w.f.h("work/other"), listed: false)
        let unknown = try w.worktree(at: w.f.h("work/unknown"), of: other, name: "unknown", listed: false)
        #expect(w.decide(unknown).detail == "git could not list the worktrees of the main repository")

        let bare = try w.repo(at: w.f.h("work/bare"))
        let ofBare = try w.worktree(at: w.f.h("work/of-bare"), of: bare, name: "of-bare")
        w.git.lists[bare]?[0] = GitWorktreeEntry(path: bare, isBare: true)
        #expect(w.decide(ofBare).reason == .outsideRuleRoot)
    }

    @Test func refusesWhenGitCannotAnswer() throws {
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        w.git.fails = true
        #expect(w.decide(worktree).reason == .outsideRuleRoot)
    }

    // MARK: - Refused: repositories inside and around

    @Test func refusesAWorktreeThatHoldsAnotherGitEntry() throws {
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        let withClone = try w.worktree(at: w.f.h("work/with-clone"), of: main, name: "with-clone")
        try w.f.dir(withClone + "/vendor/lib/.git")
        #expect(w.decide(withClone).reason == .containsGitTrackedFiles)

        let withSubmodule = try w.worktree(at: w.f.h("work/with-submodule"), of: main, name: "with-submodule")
        try w.f.file(withSubmodule + "/lib/.git")
        #expect(w.decide(withSubmodule).reason == .containsGitTrackedFiles)

        let unreadable = try w.worktree(at: w.f.h("work/unreadable"), of: main, name: "unreadable")
        w.f.lock(try w.f.dir(unreadable + "/closed"))
        #expect(w.decide(unreadable).reason == .containsGitTrackedFiles)
    }

    @Test func refusesAWorktreeAnEnclosingRepositoryTracks() throws {
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        let inside = try w.worktree(at: w.f.h("work/app/trees/one"), of: main, name: "one")
        #expect(w.decide(inside, tracked: true).reason == .containsGitTrackedFiles)
        #expect(w.decide(inside, tracked: false).verified != nil)
    }

    // MARK: - The kind stands alone

    @Test func noOtherMethodMayActOnAWorktree() throws {
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        let guardUnderTest = w.makeGuard()
        let rule = WorktreeFixture.rule

        for method in [RemovalMethod.delete, .trash, .command] {
            let action = w.action(worktree, method: method)
            #expect(guardUnderTest.check(action, catalog: [rule]).reason == .outsideRuleRoot, "\(method)")
            #expect(guardUnderTest.checkWorktree(action, catalog: [rule]).reason == .outsideRuleRoot, "\(method)")
        }
        // The path check never answers for a worktree rule.
        let target = GuardTarget(path: worktree, inode: w.f.inode(worktree), kind: .directory)
        #expect(guardUnderTest.check(target, rule: rule).reason == .outsideRuleRoot)
        #expect(!guardUnderTest.covers(rule, relative: ["work", "app-feature"], parentPath: w.real("work")))
        // A command target is not a worktree.
        let command = CleanAction(ruleID: rule.id, method: .gitWorktree, target: .command(["git", "worktree", "prune"]), estimatedBytes: 0)
        #expect(guardUnderTest.check(command, catalog: [rule]).reason == .outsideRuleRoot)
    }

    @Test func everyOtherKindStillRefusesADirectoryWithAGitEntry() throws {
        let w = try WorktreeFixture()
        let (main, worktree) = try w.standard()
        let guardUnderTest = w.makeGuard()
        let paths = Rules.paths("~/work/app-feature", "~/work/app", "~/work")
        let trash = Rules.make("test.trash-paths", Detect(kind: .paths, paths: ["~/work/app-feature"]), remove: Removal(kind: .trash))

        // The worktree, its repository and the folder around both, by delete and by trash.
        for path in [worktree, main, w.f.h("work")] {
            #expect(w.f.decide(path, paths, with: guardUnderTest).reason == .containsGitTrackedFiles, "\(path)")
        }
        #expect(guardUnderTest.check(w.action(worktree, rule: trash, method: .trash), catalog: [trash]).reason == .containsGitTrackedFiles)
        // A rule of another kind cannot borrow the worktree method.
        #expect(guardUnderTest.check(w.action(worktree, rule: paths), catalog: [paths]).reason == .outsideRuleRoot)
        #expect(guardUnderTest.checkWorktree(w.action(worktree, rule: paths), catalog: [paths]).reason == .outsideRuleRoot)
        // Files tracked by a repository stay refused as before.
        let tracked = w.f.makeGuard(git: FakeGit(.success(true)), worktrees: w.git)
        let file = try w.f.file(main + "/src/tracked.txt")
        let fileRule = Rules.paths("~/work/app/src/tracked.txt")
        #expect(w.f.decide(file, fileRule, with: tracked).reason == .containsGitTrackedFiles)
        // The manual pick of Explore and Files goes the same way.
        let item = Item(url: URL(fileURLWithPath: worktree), bytes: 1, inode: w.f.inode(worktree), modified: nil)
        #expect(ManualTrash.refusal(for: item, home: w.home, safetyGuard: guardUnderTest) == .containsGitTrackedFiles)
    }

    @Test func refusesARuleThatIsNotTheCompleteShape() throws {
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        var safe = WorktreeFixture.rule
        safe.tier = .safe
        var silent = WorktreeFixture.rule
        silent.dataLoss = nil
        var fallback = WorktreeFixture.rule
        fallback.remove.fallback = .delete
        var command = WorktreeFixture.rule
        command.remove.command = ["git", "worktree", "remove", "--force"]
        var otherDetect = WorktreeFixture.rule
        otherDetect.detect = Detect(kind: .paths, paths: ["~/work/app-feature"])
        for rule in [safe, silent, fallback, command, otherDetect] {
            #expect(w.decide(worktree, rule: rule).reason == .outsideRuleRoot)
            #expect(w.makeGuard().check(w.action(worktree, rule: rule), catalog: [rule]).reason == .outsideRuleRoot)
        }
    }

    @Test func refusesWithoutACatalog() throws {
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        let guardUnderTest = w.makeGuard()
        let action = w.action(worktree)
        #expect(guardUnderTest.checkWorktree(action, catalog: nil).reason == .catalogUnavailable)
        #expect(guardUnderTest.checkWorktree(action, catalog: []).reason == .catalogUnavailable)
        #expect(guardUnderTest.checkWorktree(action, catalog: [WorktreeFixture.rule, WorktreeFixture.rule]).reason == .catalogUnavailable)
    }

    // MARK: - The link and the list

    @Test func gitdirLineIsReadStrictly() {
        #expect(GitWorktreeLink.gitdir(inText: "gitdir: /a/.git/worktrees/x\n") == "/a/.git/worktrees/x")
        #expect(GitWorktreeLink.gitdir(inText: "gitdir: /a b/.git/worktrees/x") == "/a b/.git/worktrees/x")
        #expect(GitWorktreeLink.gitdir(inText: "gitdir: ../a/.git/worktrees/x\n") == "../a/.git/worktrees/x")
        for text in ["gitdir: /a\r\n", "gitdir:", "gitdir: ", "gitdir:/a", "GITDIR: /a", " gitdir: /a", "gitdir: /a\ngitdir: /b\n", "\ngitdir: /a\n"] {
            #expect(GitWorktreeLink.gitdir(inText: text) == nil, "\(text.debugDescription)")
        }
    }

    @Test func porcelainListIsParsed() {
        let fields = [
            "worktree /repo", "HEAD a1", "branch refs/heads/main", "",
            "worktree /repo-b with space", "HEAD b2", "detached", "locked needed for a while", "",
            "worktree /repo-c", "HEAD c3", "branch refs/heads/c", "locked", "prunable gitdir file points to non-existent location", "",
            "worktree /bare", "bare", "",
        ]
        let output = Data((fields.joined(separator: "\0") + "\0").utf8)
        #expect(GitWorktreeEntry.parse(output) == [
            GitWorktreeEntry(path: "/repo", head: "a1", branch: "refs/heads/main"),
            GitWorktreeEntry(path: "/repo-b with space", head: "b2", isDetached: true, isLocked: true),
            GitWorktreeEntry(path: "/repo-c", head: "c3", branch: "refs/heads/c", isLocked: true),
            GitWorktreeEntry(path: "/bare", isBare: true),
        ])
        #expect(GitWorktreeEntry.parse(Data()).isEmpty)
    }

    @Test func gitIsAskedWithFixedArgumentsAndEnvironment() throws {
        let runner = FakeRunner(stdout: "worktree /repo\0HEAD a1\0branch refs/heads/main\0\0")
        let commands = GitWorktreeCommands(runner: runner, executables: ["/nonexistent/git", "/bin/echo"], home: "/nonexistent/home")

        #expect(try commands.list(mainRepository: "/repo").map(\.path) == ["/repo"])
        #expect(try commands.hasIgnoredFiles(worktree: "/repo-b"))
        #expect(try commands.isReachable(commit: "a1b2", mainRepository: "/repo"))
        #expect(runner.calls == [
            ["/bin/echo", "-c", "core.fsmonitor=false", "-C", "/repo", "worktree", "list", "--porcelain", "-z"],
            ["/bin/echo", "-c", "core.fsmonitor=false", "-C", "/repo-b", "ls-files", "--others", "--ignored", "--exclude-standard", "--directory", "-z"],
            ["/bin/echo", "-c", "core.fsmonitor=false", "-C", "/repo", "for-each-ref", "--count=1", "--contains", "a1b2", "refs/heads", "refs/tags", "refs/remotes"],
        ])
        #expect(runner.commands.allSatisfy { $0.environment == GitLsFilesCheck.environment && $0.timeout != nil })
        // A commit that is not a hash never reaches git.
        #expect(throws: GitCheckError.self) { try commands.isReachable(commit: "--all", mainRepository: "/repo") }
        #expect(runner.calls.count == 3)

        let failing = GitWorktreeCommands(runner: FakeRunner(exitCode: 128), executables: ["/bin/echo"])
        #expect(throws: GitCheckError.gitFailed(128)) { try failing.list(mainRepository: "/repo") }
        let missing = GitWorktreeCommands(runner: FakeRunner(), executables: ["/nonexistent/git"])
        #expect(throws: GitCheckError.gitNotFound) { try missing.list(mainRepository: "/repo") }
    }

    @Test func removalArgumentsAreBuiltFromTheTwoPathsAndNeverForce() {
        let arguments = GitWorktreeCommands.removeArguments(mainRepository: "/home/work/app", worktree: "/home/work/app feature")
        #expect(arguments == ["-c", "core.fsmonitor=false", "-C", "/home/work/app", "worktree", "remove", "--", "/home/work/app feature"])
        #expect(!arguments.contains { $0 == "--force" || $0 == "-f" })
    }
}
