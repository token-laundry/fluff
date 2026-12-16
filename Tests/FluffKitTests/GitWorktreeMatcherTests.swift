import Foundation
import Testing

@testable import FluffKit

/// The matcher for `git-worktree` rules, with the bundled `git.stale-worktrees` rule.
/// Repositories are built by hand in a temporary directory and git is a fake, apart from
/// one test against real git.
@Suite struct GitWorktreeMatcherTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let size: Int64 = 400_000_000

    private func bundled() throws -> (rule: Rule, all: [Rule]) {
        let catalog = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory)
        return (try #require(catalog.rule(id: "git.stale-worktrees")), catalog.rules)
    }

    private func paths(_ findings: [Finding], _ w: WorktreeFixture) -> [String] {
        findings.flatMap(\.items).map { String($0.url.path.dropFirst(w.f.home.count + 1)) }.sorted()
    }

    // MARK: - The bundled rule

    @Test func bundledRulePassesValidation() throws {
        let (rule, _) = try bundled()
        #expect(RuleValidator.issues(for: rule).isEmpty)
        #expect(rule.tier == .review)
        #expect(rule.detect == Detect(kind: .gitWorktree, staleDays: ArtifactMatcher.defaultStaleDays))
        #expect(rule.remove == Removal(kind: .gitWorktree))
        #expect(rule.dataLoss?.contains("ignored files") == true)
        #expect(rule.dataLoss?.contains("detached HEAD") == true)
        #expect(rule.restore.contains("git worktree add"))
        #expect(rule.minSize.flatMap(ByteSize.parse) != nil)
    }

    @Test func aStaleWorktreeMatchesAndIsNeverPreselected() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        try w.age(worktree, days: 45, now: now)

        let findings = w.matcher().findings(for: rule, among: all, in: w.tree(["work/app-feature/src": size, "work/app/src": size]), now: now)

        #expect(findings.map(\.variant) == ["stale"])
        #expect(paths(findings, w) == ["work/app-feature"])
        #expect(findings.first?.bytes == size)
        #expect(findings.first?.preselected == false)
        #expect(findings.first?.dataLoss == rule.dataLoss)
        #expect(findings.first?.items.first?.note == nil)
    }

    @Test func aFreshWorktreeIsASecondFinding() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        let old = try w.worktree(at: w.f.h("work/old"), of: main, name: "old")
        let new = try w.worktree(at: w.f.h("work/new"), of: main, name: "new")
        try w.age(old, days: 31, now: now)
        try w.age(new, days: 29, now: now)
        // The `.git` file and a rebuilt artifact say nothing about work in the worktree.
        try w.f.file(old + "/package.json")
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-40 * 86_400)], ofItemAtPath: old + "/package.json")
        try w.f.file(old + "/node_modules/dep/index.js")

        let findings = w.matcher().findings(for: rule, among: all, in: w.tree(["work/old/src": size, "work/new/src": size]), now: now)

        #expect(findings.map(\.variant) == ["stale", "fresh"])
        #expect(findings.map { paths([$0], w) } == [["work/old"], ["work/new"]])
        #expect(findings.allSatisfy { !$0.preselected })
    }

    @Test func nothingBelowTheMinimumSizeIsReported() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        try w.age(worktree, days: 45, now: now)
        let minimum = try #require(rule.minSize.flatMap(ByteSize.parse))
        #expect(w.matcher().findings(for: rule, among: all, in: w.tree(["work/app-feature/src": minimum - 1]), now: now).isEmpty)
        #expect(w.matcher().findings(for: rule, among: all, in: w.tree(["work/app-feature/src": minimum]), now: now).count == 1)
    }

    // MARK: - Never matched

    @Test func whatIsNotALinkedWorktreeDoesNotMatch() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        try w.f.dir(main + "/.git/modules/lib")
        // A submodule: a `.git` file that points into `.git/modules`.
        try w.f.file(w.f.h("work/app/lib/src/file.txt"))
        try Data("gitdir: \(main)/.git/modules/lib\n".utf8).write(to: URL(fileURLWithPath: w.f.h("work/app/lib/.git")))
        // A clone, and a plain folder.
        try w.repo(at: w.f.h("work/clone"))
        try w.f.file(w.f.h("work/plain/src/file.txt"))
        // A locked worktree and one git does not list.
        try w.worktree(at: w.f.h("work/locked"), of: main, name: "locked", locked: true)
        try w.worktree(at: w.f.h("work/unlisted"), of: main, name: "unlisted", listed: false)
        // A worktree of a repository git cannot answer for, and one outside home.
        let silent = try w.repo(at: w.f.h("work/silent"), listed: false)
        try w.worktree(at: w.f.h("work/of-silent"), of: silent, name: "of-silent", listed: false)
        let outside = try w.repo(at: w.f.o("far"))
        try w.worktree(at: w.f.h("work/of-outside"), of: outside, name: "of-outside")
        // A repository in a protected location.
        let protected = try w.repo(at: w.f.h("Documents/notes"))
        try w.worktree(at: w.f.h("work/of-protected"), of: protected, name: "of-protected")

        let names = ["app", "app/lib", "clone", "plain", "locked", "unlisted", "silent", "of-silent", "of-outside", "of-protected"]
        let tree = w.tree(Dictionary(uniqueKeysWithValues: names.map { ("work/\($0)/src", size) }))

        #expect(w.matcher().matches(for: rule, among: all, in: tree, now: now).isEmpty)
    }

    @Test func theMainWorktreeDoesNotMatch() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let (main, _) = try w.standard()
        let matches = w.matcher().matches(for: rule, among: all, in: w.tree(["work/app/src": size, "work/app-feature/src": size]), now: now)
        #expect(matches.map(\.item.url.lastPathComponent) == ["app-feature"])
        #expect(matches.first?.mainRepository.path == w.f.h("work/app"))
        #expect(main == w.real("work/app"))
    }

    @Test func excludedLocationsAreNotSearched() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        let places = [
            "Library/Developer/tree", "Applications/tree", "Documents/tree", "Desktop/deep/tree", "work/other/.git/tree",
        ]
        for (index, place) in places.enumerated() {
            let worktree = try w.worktree(at: w.f.h(place), of: main, name: "wt\(index)")
            try w.age(worktree, days: 45, now: now)
        }
        let tree = w.tree(Dictionary(uniqueKeysWithValues: places.map { ($0 + "/src", size) }))

        #expect(w.matcher().matches(for: rule, among: all, in: tree, now: now).isEmpty)
        #expect(w.git.listCalls.isEmpty, "git is not asked about a place that is not searched")
    }

    @Test func worktreesInHiddenDirectoriesAreFound() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        let places = ["work/app/.claude/worktrees/agent", ".worktrees/one", "work/.hidden"]
        for (index, place) in places.enumerated() {
            let worktree = try w.worktree(at: w.f.h(place), of: main, name: "wt\(index)")
            try w.age(worktree, days: 45, now: now)
        }
        let tree = w.tree(Dictionary(uniqueKeysWithValues: places.map { ($0 + "/src", size) }))

        let matches = w.matcher().matches(for: rule, among: all, in: tree, now: now)
        #expect(Set(matches.map(\.item.url.path)) == Set(places.map { w.f.h($0) }))
        #expect(matches.filter(\.isStale).count == places.count)
    }

    @Test func ignoredPathsAndNestedRepositoriesAreLeftOut() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        try w.age(worktree, days: 45, now: now)
        let tree = w.tree(["work/app-feature/src": size])

        #expect(w.matcher().matches(for: rule, among: all, in: tree, now: now).count == 1)
        for ignored in ["~/work/app-feature", "~/work", "~/work/app"] {
            let ignore = IgnoreList(rules: [], paths: [ignored])
            #expect(w.matcher(ignore: ignore).matches(for: rule, among: all, in: tree, now: now).isEmpty, "\(ignored)")
        }
        // A repository inside the worktree, as the scan tree shows it.
        let nested = w.tree(["work/app-feature/src": size, "work/app-feature/vendor/lib/.git/objects": size])
        #expect(w.matcher().matches(for: rule, among: all, in: nested, now: now).isEmpty)
        // An enclosing repository that tracks the folder, and a git that cannot say.
        try w.f.dir(w.f.h("work/.git"))
        #expect(w.matcher(tracked: true).matches(for: rule, among: all, in: tree, now: now).isEmpty)
        #expect(w.matcher(tracked: false).matches(for: rule, among: all, in: tree, now: now).count == 1)
        w.git.fails = true
        #expect(w.matcher().matches(for: rule, among: all, in: tree, now: now).isEmpty)
    }

    @Test func otherRuleKindsYieldNothing() throws {
        let w = try WorktreeFixture()
        let (_, worktree) = try w.standard()
        try w.age(worktree, days: 45, now: now)
        let artifact = ArtifactFixture.rule()
        #expect(w.matcher().findings(for: artifact, among: [artifact], in: w.tree(["work/app-feature/src": size]), now: now).isEmpty)
    }

    // MARK: - What is lost

    @Test func notesSayWhatGitWouldDeleteForGood() throws {
        let (rule, all) = try bundled()
        let w = try WorktreeFixture()
        let main = try w.repo(at: w.f.h("work/app"))
        try w.worktree(at: w.f.h("work/a-clean"), of: main, name: "a-clean")
        try w.worktree(at: w.f.h("work/b-ignored"), of: main, name: "b-ignored")
        try w.worktree(at: w.f.h("work/c-lost"), of: main, name: "c-lost", detachedAt: "c3")
        try w.worktree(at: w.f.h("work/d-kept"), of: main, name: "d-kept", detachedAt: "d4")
        w.git.ignored = [w.real("work/b-ignored"), w.real("work/c-lost")]
        w.git.unreachable = ["c3"]
        let names = ["a-clean", "b-ignored", "c-lost", "d-kept"]
        let tree = w.tree(Dictionary(uniqueKeysWithValues: names.map { ("work/\($0)/src", size) }))

        let matches = w.matcher().matches(for: rule, among: all, in: tree, now: now).sorted { $0.item.url.path < $1.item.url.path }

        #expect(matches.map(\.hasIgnoredFiles) == [false, true, true, false])
        #expect(matches.map(\.losesCommits) == [false, false, true, false])
        #expect(matches.map(\.item.note) == [
            nil,
            "Holds ignored files, which git deletes for good.",
            "Holds ignored files, which git deletes for good. HEAD is detached on a commit that is on no branch or tag, so it becomes unreachable.",
            nil,
        ])
        #expect(GitWorktreeMatcher.note(hasIgnoredFiles: nil, losesCommits: nil)
            == "Could not be checked for ignored files. HEAD is detached and could not be checked against the branches.")
    }

    // MARK: - Through the engine, with real git

    @Test func engineFindsRealWorktrees() async throws {
        guard let git = RealGit() else { return }
        let (rule, _) = try bundled()
        let f = try FakeHome()
        let main = try f.dir(f.h("work/app"))
        try git("init", "-q", in: main)
        try Data("ignored.log\n".utf8).write(to: URL(fileURLWithPath: main + "/.gitignore"))
        try f.file(main + "/src/main.txt")
        try git("add", ".", in: main)
        try git("commit", "-q", "-m", "first", in: main)
        try git("worktree", "add", "-q", "-b", "feature", f.h("work/app-feature"), in: main)
        try git("worktree", "add", "-q", "-b", "kept", f.h("work/app-locked"), in: main)
        try git("worktree", "lock", f.h("work/app-locked"), in: main)
        try git("worktree", "add", "-q", "--detach", f.h("work/app-detached"), in: main)
        try f.file(f.h("work/app-detached/src/more.txt"))
        try git("add", ".", in: f.h("work/app-detached"))
        try git("commit", "-q", "-m", "on no branch", in: f.h("work/app-detached"))
        try f.file(f.h("work/app-feature/ignored.log"))
        // A submodule shaped directory inside the main worktree.
        try f.dir(main + "/.git/modules/lib")
        try f.file(main + "/lib/file.txt")
        try Data("gitdir: ../.git/modules/lib\n".utf8).write(to: URL(fileURLWithPath: main + "/lib/.git"))

        let home = URL(fileURLWithPath: f.home)
        let names = ["app", "app/lib", "app-feature", "app-locked", "app-detached"]
        var tree = TreeBuilder.tree(home: home, sizes: Dictionary(uniqueKeysWithValues: names.map { ("work/\($0)/src", size) }))
        tree = SizeTree(root: tree.root, skipped: [], scannedAt: Date().addingTimeInterval(90 * 86_400))
        let engine = RuleEngine(catalog: try RuleCatalog(rules: [rule]), home: home, sizer: EmptySizer(), runner: ProcessCommandRunner())

        let findings = try await engine.findings(in: tree)

        #expect(findings.map(\.id) == ["git.stale-worktrees#stale"])
        let items = try #require(findings.first?.items).sorted { $0.url.path < $1.url.path }
        #expect(items.map(\.url.lastPathComponent) == ["app-detached", "app-feature"])
        #expect(items.map(\.note) == [
            "HEAD is detached on a commit that is on no branch or tag, so it becomes unreachable.",
            "Holds ignored files, which git deletes for good.",
        ])
        #expect(findings.allSatisfy { !$0.preselected })
    }
}
