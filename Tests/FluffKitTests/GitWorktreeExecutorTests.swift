import Foundation
import Testing

@testable import FluffKit

/// The executor for `git-worktree` actions, and what the plan, the sheet, the CLI and
/// History make of them. Nothing here leaves the temporary directory of its fixture.
@Suite struct GitWorktreeExecutorTests {
    /// Any executable file will do as "git" when the runner is a fake.
    private static let stand = "/bin/echo"

    /// A worktree fixture with an executor over the same fake home.
    private struct Setup {
        let w: WorktreeFixture
        let log: ActionLog
        let trash: TrashFake

        init() throws {
            w = try WorktreeFixture()
            log = ActionLog(fileURL: URL(fileURLWithPath: w.f.base + "/logs/actions.jsonl"))
            trash = TrashFake(directory: w.f.base + "/trash")
        }

        func executor(
            runner: any CommandRunning, rules: [Rule] = [WorktreeFixture.rule] + ExecutorRules.all, ignore: IgnoreList = .empty,
            safetyGuard: FluffKit.Guard? = nil, gitExecutables: [String] = [GitWorktreeExecutorTests.stand]
        ) -> Executor {
            Executor(
                safetyGuard: safetyGuard ?? w.makeGuard(),
                inputs: { ExecutorInputs(rules: rules, ignoreList: ignore) },
                log: log, trash: trash, runner: runner, capacity: ExecutorFakeCapacity([100]),
                commandTimeout: 30, gitExecutables: gitExecutables, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        }

        func snapshot() throws -> [String] {
            try FileManager.default.subpathsOfDirectory(atPath: w.f.home).sorted()
        }
    }

    // MARK: - The command

    @Test func runsExactlyTheWorktreeRemoveOfTheVerifiedPaths() async throws {
        let s = try Setup()
        let (main, worktree) = try s.w.standard()
        let runner = FakeRunner()
        let before = try s.snapshot()

        let report = await s.executor(runner: runner).run(CleanPlan(actions: [s.w.action(worktree)]), dryRun: false)

        #expect(report.results.map(\.outcome) == [.done])
        let expected = ["-c", "core.fsmonitor=false", "-C", main, "worktree", "remove", "--", s.w.real("work/app-feature")]
        #expect(runner.commands == [
            Command(.path(Self.stand), arguments: expected, environment: GitLsFilesCheck.environment, timeout: 30)
        ])
        #expect(!runner.calls.joined().contains { $0 == "--force" || $0 == "-f" })
        // Git is the only thing that removes. With a git that does nothing, nothing is gone.
        #expect(try s.snapshot() == before)
        #expect(s.trash.calls.isEmpty)
        #expect(report.movedToTrash == 0)

        let entry = try #require(try s.log.entries().first)
        #expect(entry.method == .gitWorktree)
        #expect(entry.result == .done)
        #expect(entry.path == s.w.real("work/app-feature"))
        #expect(entry.command == ["git"] + expected)
        #expect(entry.trashPath == nil)
        #expect(!entry.isTrashed)
    }

    @Test func aRefusalByGitIsAFailedActionAndNothingIsRemoved() async throws {
        let s = try Setup()
        let (_, worktree) = try s.w.standard()
        let before = try s.snapshot()

        let report = await s.executor(runner: FakeRunner(exitCode: 128)).run(CleanPlan(actions: [s.w.action(worktree)]), dryRun: false)

        #expect(report.results.map(\.outcome) == [.failed(Executor.worktreeRefusedMessage)])
        #expect(Executor.worktreeRefusedMessage.contains("modified or untracked files"))
        #expect(try s.snapshot() == before)
        #expect(report.freedNow == 0)
        let entry = try #require(try s.log.entries().first)
        #expect(entry.result == .failed)
        #expect(entry.detail == Executor.worktreeRefusedMessage)
    }

    @Test func otherFailuresAreReportedInPlainWords() async throws {
        let cases: [(FakeRunner, [String], String)] = [
            (FakeRunner([:], otherwise: .error(.timedOut)), [Self.stand], "git took too long and was stopped"),
            (FakeRunner([:], otherwise: .error(.launchFailed("x"))), [Self.stand], "git could not be started"),
            (FakeRunner(), ["/nonexistent/git"], "git is not installed"),
        ]
        for (runner, executables, message) in cases {
            let s = try Setup()
            let (_, worktree) = try s.w.standard()
            let report = await s.executor(runner: runner, gitExecutables: executables)
                .run(CleanPlan(actions: [s.w.action(worktree)]), dryRun: false)
            #expect(report.results.map(\.outcome) == [.failed(message)])
            #expect(s.w.f.inode(worktree) != nil)
        }
    }

    @Test func aDryRunChecksAndRunsNothing() async throws {
        let s = try Setup()
        let (_, worktree) = try s.w.standard()
        let runner = FakeRunner()

        let report = await s.executor(runner: runner).run(CleanPlan(actions: [s.w.action(worktree)]), dryRun: true)

        #expect(report.results.map(\.outcome) == [.done])
        #expect(runner.calls.isEmpty)
        #expect(s.w.git.listCalls.count == 1, "the guard still runs")
        let entry = try #require(try s.log.entries().first)
        #expect(entry.result == .planned && entry.dryRun && entry.method == .gitWorktree)
    }

    @Test func whatTheGuardRefusesNeverReachesGit() async throws {
        let s = try Setup()
        let (main, worktree) = try s.w.standard()
        let locked = try s.w.worktree(at: s.w.f.h("work/locked"), of: main, name: "locked", locked: true)
        let clone = try s.w.repo(at: s.w.f.h("work/clone"))
        let plain = try s.w.f.dir(s.w.f.h("work/plain"))
        let runner = FakeRunner()
        let before = try s.snapshot()
        let plan = CleanPlan(actions: [
            s.w.action(locked),
            s.w.action(clone),
            s.w.action(plain),
            s.w.action(worktree, inode: .some(1)),
            s.w.action(worktree, method: .delete),
            s.w.action(worktree, method: .trash),
            s.w.action(worktree, rule: ExecutorRules.trash),
            s.w.action(worktree, rule: ExecutorRules.trash, method: .trash),
            CleanAction(ruleID: "test.unknown", method: .gitWorktree, target: .path(URL(fileURLWithPath: worktree), inode: 1), estimatedBytes: 0),
        ])

        let report = await s.executor(runner: runner).run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [
            .refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .refused(.identityChanged),
            .refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .refused(.outsideRuleRoot),
            .refused(.catalogUnavailable),
        ])
        #expect(runner.calls.isEmpty)
        #expect(s.trash.calls.isEmpty)
        #expect(try s.snapshot() == before)
    }

    @Test func ignoreListAndMissingCatalogRefuse() async throws {
        let s = try Setup()
        let (_, worktree) = try s.w.standard()
        let runner = FakeRunner()
        let plan = CleanPlan(actions: [s.w.action(worktree)])

        for ignore in [
            IgnoreList(rules: ["test.worktrees"], paths: []), IgnoreList(rules: [], paths: ["~/work/app-feature"]),
            IgnoreList(rules: [], paths: ["~/work/app"]),
        ] {
            let report = await s.executor(runner: runner, ignore: ignore).run(plan, dryRun: false)
            #expect(report.results.map(\.outcome) == [.refused(.denylisted)])
        }
        let failing = Executor(
            safetyGuard: s.w.makeGuard(), inputs: { throw TestFailure() }, log: s.log, trash: s.trash, runner: runner,
            capacity: ExecutorFakeCapacity([100]), gitExecutables: [Self.stand])
        #expect(await failing.run(plan, dryRun: false).results.map(\.outcome) == [.refused(.catalogUnavailable)])
        #expect(runner.calls.isEmpty)
    }

    // MARK: - Real git

    @Test func realGitRemovesAWorktreeWhoseOnlyExtraFileIsIgnoredByTheUsersOwnIgnoreFile() async throws {
        guard let git = RealGit() else { return }
        let s = try Setup()
        let f = s.w.f
        let main = try f.dir(f.h("work/app"))
        try git("init", "-q", in: main)
        try f.file(main + "/src/main.txt")
        try git("add", ".", in: main)
        try git("commit", "-q", "-m", "first", in: main)
        let worktree = f.h("work/app-finder")
        try git("worktree", "add", "-q", "-b", "finder", worktree, in: main)
        try f.file(worktree + "/.DS_Store")
        let inspector = GitWorktreeCommands(home: f.home)
        func run() async -> ExecutorReport {
            let real = f.makeGuard(git: GitLsFilesCheck(), worktrees: inspector)
            return await s.executor(runner: ProcessCommandRunner(), safetyGuard: real, gitExecutables: GitLsFilesCheck.standardExecutables)
                .run(CleanPlan(actions: [s.w.action(worktree)]), dryRun: false)
        }

        // Without an ignore file the file is untracked, and git refuses.
        #expect(try !inspector.hasIgnoredFiles(worktree: worktree))
        #expect(await run().results.map(\.outcome) == [.failed(Executor.worktreeRefusedMessage)])
        #expect(FileManager.default.fileExists(atPath: worktree + "/.DS_Store"))

        // With the ignore file of the user it is an ignored file: reported, and git removes.
        try Data(".DS_Store\n".utf8).write(to: URL(fileURLWithPath: f.home + "/.gitignore_global"))
        try Data("[core]\n\texcludesfile = ~/.gitignore_global\n".utf8).write(to: URL(fileURLWithPath: f.home + "/.gitconfig"))
        #expect(try inspector.hasIgnoredFiles(worktree: worktree))
        #expect(await run().results.map(\.outcome) == [.done])
        #expect(!FileManager.default.fileExists(atPath: worktree))
    }

    @Test func realGitRemovesACleanWorktreeAndRefusesADirtyOne() async throws {
        guard let git = RealGit() else { return }
        let s = try Setup()
        let f = s.w.f
        let main = try f.dir(f.h("work/app"))
        try git("init", "-q", in: main)
        try Data("ignored.env\n".utf8).write(to: URL(fileURLWithPath: main + "/.gitignore"))
        try f.file(main + "/src/main.txt")
        try git("add", ".", in: main)
        try git("commit", "-q", "-m", "first", in: main)
        let clean = f.h("work/app-clean")
        let dirty = f.h("work/app-dirty")
        let edited = f.h("work/app-edited")
        let locked = f.h("work/app-locked")
        // Agent tooling keeps worktrees in a hidden folder inside the repository.
        let hidden = f.h("work/app/.claude/worktrees/agent")
        for (path, branch) in [(clean, "clean"), (dirty, "dirty"), (edited, "edited"), (locked, "locked"), (hidden, "hidden")] {
            try git("worktree", "add", "-q", "-b", branch, path, in: main)
        }
        try git("worktree", "lock", locked, in: main)
        try f.file(clean + "/ignored.env")
        try f.file(dirty + "/untracked.txt")
        try Data("changed".utf8).write(to: URL(fileURLWithPath: edited + "/src/main.txt"))

        let real = f.makeGuard(git: GitLsFilesCheck(), worktrees: GitWorktreeCommands(home: f.home))
        let executor = s.executor(runner: ProcessCommandRunner(), safetyGuard: real, gitExecutables: GitLsFilesCheck.standardExecutables)
        let plan = CleanPlan(actions: [clean, dirty, edited, locked, main, hidden].map { s.w.action($0) })

        let report = await executor.run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [
            .done, .failed(Executor.worktreeRefusedMessage), .failed(Executor.worktreeRefusedMessage),
            .refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .done,
        ])
        #expect(f.inode(hidden) == nil, "a worktree in a hidden folder of its repository is removed like any other")
        #expect(f.inode(clean) == nil, "git removed the clean worktree, its ignored file included")
        #expect(f.inode(dirty + "/untracked.txt") != nil)
        #expect(try String(contentsOfFile: edited + "/src/main.txt", encoding: .utf8) == "changed")
        #expect(f.inode(locked + "/src/main.txt") != nil)
        #expect(f.inode(main + "/src/main.txt") != nil)
        // The branch and its commit stay in the repository.
        #expect(try git("branch", "--list", "clean", in: main).contains("clean"))
        #expect(try GitWorktreeCommands().list(mainRepository: s.w.real("work/app")).count == 4)
        #expect(s.trash.calls.isEmpty)
    }

    // MARK: - Plan, sheet, CLI and History

    private func finding(_ s: Setup, _ worktrees: [String], note: String? = nil) -> Finding {
        let items = worktrees.map { Item(url: URL(fileURLWithPath: $0), bytes: 500, inode: s.w.f.inode($0), modified: nil, note: note) }
        return Finding(rule: WorktreeFixture.rule, items: items, bytes: 500 * Int64(items.count), lastUsed: nil, preselected: true, variant: "stale")
    }

    @Test func thePlanHoldsOnePathActionPerWorktreeAndNothingFromTheRule() throws {
        let s = try Setup()
        let main = try s.w.repo(at: s.w.f.h("work/app"))
        let one = try s.w.worktree(at: s.w.f.h("work/one"), of: main, name: "one")
        let two = try s.w.worktree(at: s.w.f.h("work/two"), of: main, name: "two")
        let finding = finding(s, [one, two])
        #expect(!finding.preselected, "a rule with dataLoss is never preselected")

        // Git does not have to be a tool of the runner's lookup: the delete engine finds it.
        let output = ExecutorPlanBuilder(isToolInstalled: { _ in false }).plan(for: [finding])

        #expect(output.unavailableRuleIDs.isEmpty)
        #expect(output.plan.actions.map(\.method) == [.gitWorktree, .gitWorktree])
        #expect(output.plan.actions.map(\.target) == [
            .path(URL(fileURLWithPath: one), inode: s.w.f.inode(one)), .path(URL(fileURLWithPath: two), inode: s.w.f.inode(two)),
        ])
    }

    @Test func theSheetAsksForTheAcknowledgementAndShowsTheNote() throws {
        let s = try Setup()
        let (_, worktree) = try s.w.standard()
        let note = "Holds ignored files, which git deletes for good."
        var confirmation = CleanUpConfirmation(findings: [finding(s, [worktree], note: note)], builder: ExecutorPlanBuilder(), home: s.w.home)

        #expect(confirmation.requiresDataLossAcknowledgement)
        #expect(!confirmation.canRun)
        confirmation.acknowledgedDataLoss = true
        #expect(confirmation.canRun)
        let row = try #require(confirmation.rows.first)
        #expect(row.target == "~/work/app-feature")
        #expect(row.methodTitle == "Git")
        #expect(row.note == note)
        #expect(row.dataLoss == WorktreeFixture.rule.dataLoss)
        #expect(confirmation.groups.map(\.isDataLoss) == [true])
        #expect(CleanUpText.runButtonTitle(methods: confirmation.methods, actionCount: 2) == "Remove 2 worktrees")
        #expect(CleanUpText.outcome(.done, method: .gitWorktree) == "Removed by git.")
        #expect(CleanUpText.methodDescription(.gitWorktree).contains("never forced"))
        #expect(CleanUpText.outcome(.failed(Executor.worktreeRefusedMessage), method: .gitWorktree).hasPrefix("Failed: git did not remove"))
    }

    @Test func historyShowsAWorktreeLikeACommandWithoutPutBack() {
        func entry(_ result: ActionLogResult, detail: String? = nil) -> ActionLogEntry {
            ActionLogEntry(
                time: Date(timeIntervalSince1970: 1_800_000_000), actionID: UUID(), ruleID: "git.stale-worktrees", method: .gitWorktree,
                path: "/Users/sample/work/app-feature", command: ["git", "-C", "/Users/sample/work/app", "worktree", "remove"],
                estimatedBytes: 500, bytes: 400, result: result, detail: detail)
        }
        let rows = HistoryActions.rows(
            entries: [entry(.done), entry(.failed, detail: Executor.worktreeRefusedMessage)],
            ruleName: { _ in "Stale git worktrees" }, home: "/Users/sample", presence: { _ in .present })

        #expect(rows.map(\.kind) == [.command, .command])
        #expect(rows.map(\.target) == ["~/work/app-feature", "~/work/app-feature"])
        #expect(rows.allSatisfy { $0.restore == .notApplicable })
        #expect(Set(rows.map(HistoryActions.statusText)) == ["Cleaned by its own tool", "Cleanup command failed"])
        #expect(ActionLog.restorable(in: [entry(.done)]).isEmpty)
        // The method survives a round trip through a log line.
        #expect(ActionLogMethod(.gitWorktree) == .gitWorktree)
        #expect(ActionLogMethod(rawValue: "git-worktree") == .gitWorktree)
    }

    @Test func cleanNeedsAcceptDataLossAndPrintsTheNote() async throws {
        let s = try Setup()
        let (_, worktree) = try s.w.standard()
        let runner = FakeRunner()
        let executor = s.executor(runner: runner)
        let found = finding(s, [worktree], note: "Holds ignored files, which git deletes for good.")
        let home = s.w.home
        let environment = CLIEnvironment(
            home: home,
            health: { CLIFixture.report() },
            catalog: { try RuleCatalog(rules: [WorktreeFixture.rule]) },
            scan: { _ in CLIScanResult(findings: [found], unavailable: [], tree: nil) },
            plan: { ExecutorPlanBuilder().plan(for: $0) },
            execute: { plan, dryRun in await executor.run(plan, dryRun: dryRun) },
            manualRefusal: { _ in nil },
            now: { Date() })
        func run(_ arguments: String...) async -> (Int32, CLICapture) {
            let capture = CLICapture()
            return (await CLI.run(arguments: arguments, environment: environment, output: capture.output), capture)
        }

        // Without the rule named nothing is planned: the finding is never preselected.
        #expect(await run("clean", "--full", "--yes", "--accept-data-loss").1.out == "Nothing to clean.")

        let (planCode, plan) = await run("clean", "--full", "--rule", "test.worktrees")
        #expect(planCode == 0)
        #expect(plan.out.contains("git-worktree"))
        #expect(plan.out.contains("~/work/app-feature"))
        #expect(plan.out.contains("Loses data: Ignored files are deleted for good."))
        #expect(plan.out.contains("Note: Holds ignored files, which git deletes for good."))

        let (refusedCode, refused) = await run("clean", "--full", "--rule", "test.worktrees", "--yes")
        #expect(refusedCode == 1)
        #expect(refused.err.contains("--accept-data-loss"))
        #expect(runner.calls.isEmpty)

        let (code, done) = await run("clean", "--full", "--rule", "test.worktrees", "--yes", "--accept-data-loss", "--json")
        #expect(code == 0)
        #expect(runner.calls.count == 1)
        let action = try #require((try done.json()["results"] as? [[String: Any]])?.first)
        #expect(action["method"] as? String == "git-worktree")
        #expect(action["outcome"] as? String == "done")
        #expect(action["note"] as? String == "Holds ignored files, which git deletes for good.")
        #expect(action["command"] is NSNull)
    }
}
