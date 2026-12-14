import Foundation
import Testing

@testable import FluffKit

@Suite struct ExecutorTests {
    // MARK: - Delete

    @Test func deletesAFileAndADirectoryTree() async throws {
        let f = try ExecutorFixture()
        let file = try f.home.file(f.home.h("Library/Caches/go-build/ab/object"))
        let tree = try f.home.dir(f.home.h(".npm/_cacache"))
        try f.home.file(tree + "/index/a/b/entry")
        try f.home.file(tree + "/.hidden")
        let kept = try f.home.file(f.home.o("kept/data"))
        try f.home.link(tree + "/index/escape", to: f.home.o("kept"))
        let sibling = try f.home.file(f.home.h("Library/Caches/go-build/ab/sibling"))

        let plan = CleanPlan(actions: [f.action(file, ExecutorRules.delete), f.action(tree, ExecutorRules.delete)])
        let report = await f.executor().run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [.done, .done])
        #expect(!f.exists(file))
        #expect(!f.exists(tree))
        #expect(f.exists(sibling))
        #expect(f.exists(kept), "a symlink inside the target must be removed as a link, not followed")
        #expect(f.trash.calls.isEmpty)

        let entries = try f.log.entries()
        #expect(entries.map(\.result) == [.done, .done])
        #expect(entries.map(\.method) == [.delete, .delete])
        #expect(entries.map(\.ruleID) == ["test.paths", "test.paths"])
        #expect(entries.map(\.path) == [f.home.realHome + "/Library/Caches/go-build/ab/object", f.home.realHome + "/.npm/_cacache"])
        #expect(entries.allSatisfy { !$0.dryRun && $0.estimatedBytes == 10 && ($0.bytes ?? 0) > 0 })
        #expect(entries.map(\.actionID) == plan.actions.map(\.id))
    }

    @Test func deletesATreeWithReadOnlyDirectories() async throws {
        let f = try ExecutorFixture()
        let tree = try f.home.dir(f.home.h(".npm/_cacache"))
        try f.home.file(tree + "/pkg/file")
        chmod(tree + "/pkg", 0o555)

        let report = await f.executor().run(CleanPlan(actions: [f.action(tree, ExecutorRules.delete)]), dryRun: false)

        #expect(report.results.map(\.outcome) == [.done])
        #expect(!f.exists(tree))
    }

    @Test func removalRefusesAnotherInode() throws {
        let f = try ExecutorFixture()
        let file = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let inode = try #require(f.home.inode(file))

        #expect(throws: ExecutorRemovalError.identityChanged) {
            try ExecutorRemoval.remove(resolvedPath: file, expectedInode: inode &+ 1)
        }
        #expect(throws: ExecutorRemovalError.identityChanged) {
            try ExecutorRemoval.remove(resolvedPath: f.home.h("Library/Caches/go-build/missing"), expectedInode: inode)
        }
        #expect(f.exists(file))
    }

    // MARK: - Trash and restore

    @Test func trashesAndRecordsWhereItWent() async throws {
        let f = try ExecutorFixture()
        let models = try f.home.dir(f.home.h("Models"))
        try f.home.file(models + "/weights.bin")

        let report = await f.executor().run(CleanPlan(actions: [f.action(models, ExecutorRules.trash)]), dryRun: false)

        let result = try #require(report.results.first)
        let trashURL = try #require(result.trashURL)
        #expect(result.outcome == .done)
        #expect(!f.exists(models))
        #expect(f.exists(trashURL.path + "/weights.bin"))
        #expect(trashURL.path.hasPrefix(f.home.base + "/trash/"))
        #expect(report.movedToTrash > 0)

        let entry = try #require(try f.log.entries().first)
        #expect(entry.method == .trash)
        #expect(entry.trashPath == trashURL.path)
        #expect(entry.path == f.home.realHome + "/Models")
        #expect(entry.inode == f.home.inode(trashURL.path))
        #expect(entry.bytes == report.movedToTrash)
        #expect(try f.log.restorableEntries() == [entry])
    }

    @Test func restoreMovesTheItemBackAndRecordsIt() async throws {
        let f = try ExecutorFixture()
        let models = try f.home.dir(f.home.h("Models"))
        try f.home.file(models + "/weights.bin")
        _ = await f.executor().run(CleanPlan(actions: [f.action(models, ExecutorRules.trash)]), dryRun: false)
        let entry = try #require(try f.log.restorableEntries().first)

        let restored = try TrashRestorer(log: f.log).restore(entry)

        #expect(restored.path == f.home.realHome + "/Models")
        #expect(f.exists(models + "/weights.bin"))
        #expect(!f.exists(try #require(entry.trashPath)))
        let last = try #require(try f.log.entries().last)
        #expect(last.method == .restore)
        #expect(last.result == .done)
        #expect(last.restores == entry.id)
        #expect(try f.log.restorableEntries().isEmpty)
        #expect(throws: TrashRestoreError.notRestorable) { try TrashRestorer(log: f.log).restore(entry) }
    }

    @Test func restoreRefusesWhenTheDestinationExists() async throws {
        let f = try ExecutorFixture()
        let models = try f.home.dir(f.home.h("Models"))
        try f.home.file(models + "/weights.bin")
        _ = await f.executor().run(CleanPlan(actions: [f.action(models, ExecutorRules.trash)]), dryRun: false)
        let entry = try #require(try f.log.restorableEntries().first)
        let trashPath = try #require(entry.trashPath)

        // Something new at the original path, in turn a directory, a file and a dangling link.
        try f.home.file(models + "/new.bin")
        #expect(throws: TrashRestoreError.destinationExists) { try TrashRestorer(log: f.log).restore(entry) }
        #expect(f.exists(models + "/new.bin"))
        #expect(f.exists(trashPath + "/weights.bin"))

        try FileManager.default.moveItem(atPath: models, toPath: f.home.h("Models-new"))
        try f.home.link(models, to: f.home.o("nowhere"))
        #expect(throws: TrashRestoreError.destinationExists) { try TrashRestorer(log: f.log).restore(entry) }
        #expect(f.exists(trashPath + "/weights.bin"))
        #expect(try f.log.entries().count == 1)
    }

    @Test func restoreRefusesWhatItCannotVerify() async throws {
        let f = try ExecutorFixture()
        let models = try f.home.dir(f.home.h("Models"))
        _ = await f.executor().run(CleanPlan(actions: [f.action(models, ExecutorRules.trash)]), dryRun: false)
        let entry = try #require(try f.log.restorableEntries().first)
        let trashPath = try #require(entry.trashPath)
        let restorer = TrashRestorer(log: f.log)

        // Another item took the trashed one's place.
        try FileManager.default.moveItem(atPath: trashPath, toPath: trashPath + "-moved")
        try f.home.dir(trashPath)
        #expect(throws: TrashRestoreError.trashedItemChanged) { try restorer.restore(entry) }

        // Nothing is there at all.
        try FileManager.default.moveItem(atPath: trashPath, toPath: trashPath + "-other")
        #expect(throws: TrashRestoreError.trashedItemMissing) { try restorer.restore(entry) }
        #expect(try f.log.restorableEntries().isEmpty)

        // Entries that are not a completed move to the Trash.
        let deleted = ActionLogEntry(time: Date(), actionID: nil, ruleID: "r", method: .delete, path: models, estimatedBytes: 0, result: .done)
        let dry = ActionLogEntry(
            time: Date(), actionID: nil, ruleID: "r", method: .trash, path: models, estimatedBytes: 0, result: .planned,
            dryRun: true, trashPath: trashPath)
        #expect(throws: TrashRestoreError.notRestorable) { try restorer.restore(deleted) }
        #expect(throws: TrashRestoreError.notRestorable) { try restorer.restore(dry) }
        #expect(!f.exists(models))
    }

    @Test func aFailedTrashIsReported() async throws {
        let f = try ExecutorFixture()
        let models = try f.home.dir(f.home.h("Models"))
        let failing = TrashFake(directory: f.home.base + "/trash", failing: true)

        let report = await f.executor(trash: failing).run(CleanPlan(actions: [f.action(models, ExecutorRules.trash)]), dryRun: false)

        #expect(report.results.map(\.outcome) == [.failed("could not be moved to the Trash")])
        #expect(f.exists(models))
        #expect(report.movedToTrash == 0)
        #expect(try f.log.entries().map(\.result) == [.failed])
    }

    // MARK: - Commands

    private static let prune = CleanAction(
        ruleID: "test.prune", method: .command, target: .command(["tool", "prune", "--all"]), estimatedBytes: 500)

    @Test func runsTheRuleCommandThroughTheRunner() async throws {
        let f = try ExecutorFixture()
        let runner = FakeRunner()
        let capacity = ExecutorFakeCapacity([100, 100, 340, 340])

        let report = await f.executor(runner: runner, capacity: capacity).run(CleanPlan(actions: [Self.prune]), dryRun: false)

        #expect(report.results.map(\.outcome) == [.done])
        #expect(runner.commands == [Command(.tool("tool"), arguments: ["prune", "--all"], timeout: 30)])
        #expect(report.freedNow == 240)
        let entry = try #require(try f.log.entries().first)
        #expect(entry.command == ["tool", "prune", "--all"])
        #expect(entry.path == nil)
        #expect(entry.method == .command)
        #expect(entry.bytes == 240)
        #expect(entry.estimatedBytes == 500)
    }

    @Test func commandFailuresAreReported() async throws {
        let cases: [(FakeRunner, String)] = [
            (FakeRunner(exitCode: 3), "tool exited with code 3"),
            (FakeRunner([:]), "tool is not installed"),
            (FakeRunner([:], otherwise: .error(.timedOut)), "tool took too long and was stopped"),
            (FakeRunner([:], otherwise: .error(.launchFailed("x"))), "tool could not be started"),
        ]
        for (runner, message) in cases {
            let f = try ExecutorFixture()
            let report = await f.executor(runner: runner).run(CleanPlan(actions: [Self.prune]), dryRun: false)
            #expect(report.results.map(\.outcome) == [.failed(message)])
            #expect(report.freedNow == 0)
            #expect(try f.log.entries().map(\.result) == [.failed])
        }
    }

    @Test func aCommandTheRuleDoesNotDeclareNeverRuns() async throws {
        let f = try ExecutorFixture()
        let runner = FakeRunner()
        let plan = CleanPlan(actions: [
            CleanAction(ruleID: "test.prune", method: .command, target: .command(["tool", "prune", "--all", "--force"]), estimatedBytes: 0),
            CleanAction(ruleID: "test.prune", method: .command, target: .command(["sh", "-c", "tool prune --all"]), estimatedBytes: 0),
            CleanAction(ruleID: "test.paths", method: .command, target: .command(["tool", "prune", "--all"]), estimatedBytes: 0),
            CleanAction(ruleID: "test.unknown", method: .command, target: .command(["tool", "prune", "--all"]), estimatedBytes: 0),
        ])

        let report = await f.executor(runner: runner).run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [
            .refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .refused(.catalogUnavailable),
        ])
        #expect(runner.calls.isEmpty)
    }

    @Test func aRuleCommandWithAPathAsExecutableNeverRuns() async throws {
        let f = try ExecutorFixture()
        let runner = FakeRunner()
        let rule = Rules.make(
            "test.path-tool", Detect(kind: .paths, paths: ["~/.cache/x"]), remove: Removal(kind: .command, command: ["/tmp/tool", "prune"]))
        let action = CleanAction(ruleID: rule.id, method: .command, target: .command(["/tmp/tool", "prune"]), estimatedBytes: 0)

        let report = await f.executor(inputs: { ExecutorInputs(rules: [rule], ignoreList: .empty) }, runner: runner)
            .run(CleanPlan(actions: [action]), dryRun: false)

        #expect(report.results.map(\.outcome) == [.refused(.outsideRuleRoot)])
        #expect(runner.calls.isEmpty)
    }

    // MARK: - Guard before every action

    @Test func aTargetSwappedForASymlinkIsRefused() async throws {
        let f = try ExecutorFixture()
        let cache = try f.home.dir(f.home.h("Library/Caches/go-build"))
        try f.home.file(cache + "/object")
        let models = try f.home.dir(f.home.h("Models"))
        let precious = try f.home.file(f.home.o("precious/document"))
        let plan = CleanPlan(actions: [f.action(cache, ExecutorRules.delete), f.action(models, ExecutorRules.trash)])

        // Between plan and execution both targets are replaced by links that lead out of home.
        try FileManager.default.moveItem(atPath: cache, toPath: f.home.o("moved-cache"))
        try FileManager.default.moveItem(atPath: models, toPath: f.home.o("moved-models"))
        try f.home.link(cache, to: f.home.o("precious"))
        try f.home.link(models, to: f.home.o("precious"))
        let before = try f.snapshot()

        let report = await f.executor().run(plan, dryRun: false)

        #expect(report.results.count == 2)
        for result in report.results {
            guard case .refused(let reason) = result.outcome else {
                Issue.record("expected a refusal, got \(result.outcome)")
                continue
            }
            #expect([.symlinkEscape, .identityChanged].contains(reason))
        }
        #expect(f.exists(precious))
        #expect(try f.snapshot() == before)
        #expect(f.trash.calls.isEmpty)
        #expect(try f.log.entries().map(\.result) == [.refused, .refused])
    }

    @Test func aParentSwappedForASymlinkIsRefused() async throws {
        let f = try ExecutorFixture()
        let object = try f.home.file(f.home.h("Library/Caches/go-build/ab/object"))
        let precious = try f.home.file(f.home.o("elsewhere/ab/object"))
        let plan = CleanPlan(actions: [f.action(object, ExecutorRules.delete)])

        try FileManager.default.moveItem(atPath: f.home.h("Library/Caches/go-build"), toPath: f.home.o("moved"))
        try f.home.link(f.home.h("Library/Caches/go-build"), to: f.home.o("elsewhere"))

        let report = await f.executor().run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [.refused(.symlinkEscape)])
        #expect(f.exists(precious))
    }

    @Test func aReplacedTargetIsRefusedAndTheRunContinues() async throws {
        let f = try ExecutorFixture()
        let stale = try f.home.file(f.home.h("Library/Caches/go-build/stale"))
        let fresh = try f.home.file(f.home.h("Library/Caches/go-build/fresh"))
        let outside = try f.home.file(f.home.o("file"))
        let denied = try f.home.file(f.home.h("Documents/report"))
        let plan = CleanPlan(actions: [
            f.action(stale, ExecutorRules.delete),
            f.action(outside, ExecutorRules.delete),
            f.action(denied, ExecutorRules.delete),
            f.action(fresh, ExecutorRules.trash, method: .delete),
            f.action(fresh, ExecutorRules.delete, method: .trash),
            f.action(fresh, ExecutorRules.delete),
        ])

        // The scanned file is gone and a new one has its name.
        try FileManager.default.moveItem(atPath: stale, toPath: f.home.o("old-stale"))
        try Data("new content".utf8).write(to: URL(fileURLWithPath: stale))

        let report = await f.executor().run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [
            .refused(.identityChanged), .refused(.outsideHome), .refused(.denylisted),
            .refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .done,
        ])
        #expect(f.exists(stale))
        #expect(f.exists(outside))
        #expect(f.exists(denied))
        #expect(!f.exists(fresh))
        let entries = try f.log.entries()
        #expect(entries.count == 6)
        #expect(entries.map(\.reason) == ["identityChanged", "outsideHome", "denylisted", "outsideRuleRoot", "outsideRuleRoot", nil])
    }

    @Test func refusesEverythingWhenTheCatalogOrIgnoreListFailedToLoad() async throws {
        let f = try ExecutorFixture()
        let file = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let runner = FakeRunner()
        let plan = CleanPlan(actions: [f.action(file, ExecutorRules.delete), Self.prune])
        let before = try f.snapshot()

        let report = await f.executor(inputs: { throw TestFailure() }, runner: runner).run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [.refused(.catalogUnavailable), .refused(.catalogUnavailable)])
        #expect(try f.snapshot() == before)
        #expect(runner.calls.isEmpty)
        #expect(report.freedNow == 0)
        #expect(try f.log.entries().map(\.reason) == ["catalogUnavailable", "catalogUnavailable"])
    }

    @Test func standardInputsFailOnAnUnreadableIgnoreFile() throws {
        let f = try ExecutorFixture()
        let location = IgnoreList.defaultLocation(home: URL(fileURLWithPath: f.home.home))
        try f.home.dir(location.deletingLastPathComponent().path)
        try Data("{ not json".utf8).write(to: location)

        #expect(throws: (any Error).self) { try ExecutorInputs.load(home: URL(fileURLWithPath: f.home.home)) }
    }

    @Test func ignoredRulesAndPathsAreRefused() async throws {
        let f = try ExecutorFixture()
        let object = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let models = try f.home.dir(f.home.h("Models"))
        let runner = FakeRunner()
        let ignore = IgnoreList(rules: ["test.prune", "test.trash"], paths: ["~/Library/Caches/go-build"])
        let plan = CleanPlan(actions: [f.action(object, ExecutorRules.delete), f.action(models, ExecutorRules.trash), Self.prune])

        let report = await f.executor(inputs: { ExecutorInputs(rules: ExecutorRules.all, ignoreList: ignore) }, runner: runner)
            .run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [.refused(.denylisted), .refused(.denylisted), .refused(.denylisted)])
        #expect(f.exists(object))
        #expect(f.exists(models))
        #expect(runner.calls.isEmpty)
        #expect(f.trash.calls.isEmpty)
    }

    // MARK: - Dry run

    @Test func dryRunChangesNothingAndLogsTheSameLinesMarkedDry() async throws {
        let f = try ExecutorFixture()
        let object = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let models = try f.home.dir(f.home.h("Models"))
        try f.home.file(models + "/weights.bin")
        let outside = try f.home.file(f.home.o("file"))
        let runner = FakeRunner()
        let plan = CleanPlan(actions: [
            f.action(object, ExecutorRules.delete), f.action(models, ExecutorRules.trash), Self.prune,
            f.action(outside, ExecutorRules.delete),
        ])
        let before = try f.snapshot()

        let dry = await f.executor(runner: runner, capacity: ExecutorFakeCapacity([100, 900])).run(plan, dryRun: true)

        #expect(dry.dryRun)
        #expect(dry.results.map(\.outcome) == [.done, .done, .done, .refused(.outsideHome)])
        #expect(dry.results.allSatisfy { $0.trashURL == nil })
        #expect(dry.results.map(\.action) == plan.actions)
        #expect(try f.snapshot() == before)
        #expect(runner.calls.isEmpty)
        #expect(f.trash.calls.isEmpty)
        #expect(dry.freedNow == 0)
        #expect(dry.movedToTrash == 0)
        let dryEntries = try f.log.entries()
        #expect(dryEntries.map(\.result) == [.planned, .planned, .planned, .refused])
        #expect(dryEntries.allSatisfy { $0.dryRun })
        #expect(dryEntries.allSatisfy { $0.trashPath == nil })
        #expect(try f.log.restorableEntries().isEmpty)

        // The real run logs the same lines, apart from the dry mark and what only a real run knows.
        let real = await f.executor(runner: runner).run(plan, dryRun: false)
        #expect(real.results.map(\.outcome) == dry.results.map(\.outcome))
        let realEntries = Array(try f.log.entries().dropFirst(4))
        #expect(realEntries.map(\.result) == [.done, .done, .done, .refused])
        #expect(realEntries.allSatisfy { !$0.dryRun })
        #expect(realEntries.map(\.actionID) == dryEntries.map(\.actionID))
        #expect(realEntries.map(\.ruleID) == dryEntries.map(\.ruleID))
        #expect(realEntries.map(\.method) == dryEntries.map(\.method))
        #expect(realEntries.map(\.path) == dryEntries.map(\.path))
        #expect(realEntries.map(\.command) == dryEntries.map(\.command))
        #expect(realEntries.map(\.estimatedBytes) == dryEntries.map(\.estimatedBytes))
        #expect(realEntries.map(\.reason) == dryEntries.map(\.reason))
        #expect(realEntries[0].bytes == dryEntries[0].bytes)
        #expect(realEntries[1].bytes == dryEntries[1].bytes)
        #expect(runner.calls == [["tool", "prune", "--all"]])
    }

    // MARK: - Totals

    @Test func totalsComeFromFreeSpaceAndFromWhatWasTrashed() async throws {
        let f = try ExecutorFixture()
        let object = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let models = try f.home.dir(f.home.h("Models"))
        try f.home.file(models + "/weights.bin")
        let plan = CleanPlan(actions: [f.action(object, ExecutorRules.delete, bytes: 999_999), f.action(models, ExecutorRules.trash, bytes: 999_999)])

        let report = await f.executor(capacity: ExecutorFakeCapacity([1000, 5096])).run(plan, dryRun: false)

        #expect(report.freedNow == 4096)
        let trashed = try #require(try f.log.entries().last?.bytes)
        #expect(report.movedToTrash == trashed)
        #expect(report.movedToTrash > 0 && report.movedToTrash < 999_999, "measured, not the estimate")
    }

    @Test func freedNowIsNeverNegativeAndNilWhenUnreadable() async throws {
        let f = try ExecutorFixture()
        let first = try f.home.file(f.home.h("Library/Caches/go-build/a"))
        let second = try f.home.file(f.home.h("Library/Caches/go-build/b"))

        let shrunk = await f.executor(capacity: ExecutorFakeCapacity([1000, 400]))
            .run(CleanPlan(actions: [f.action(first, ExecutorRules.delete)]), dryRun: false)
        #expect(shrunk.freedNow == 0)

        let unreadable = await f.executor(capacity: ExecutorFakeCapacity([nil]))
            .run(CleanPlan(actions: [f.action(second, ExecutorRules.delete)]), dryRun: false)
        #expect(unreadable.results.map(\.outcome) == [.done])
        #expect(unreadable.freedNow == nil)
    }

    // MARK: - Log and stream

    @Test func nothingRunsWhenTheLogCannotBeWritten() async throws {
        let f = try ExecutorFixture()
        let object = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let blocker = try f.home.file(f.home.base + "/blocked")
        let log = ActionLog(fileURL: URL(fileURLWithPath: blocker + "/actions.jsonl"))
        let runner = FakeRunner()
        let plan = CleanPlan(actions: [f.action(object, ExecutorRules.delete), Self.prune])

        let report = await f.executor(log: log, runner: runner).run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == Array(repeating: .failed("the action log cannot be written, so nothing was done"), count: 2))
        #expect(f.exists(object))
        #expect(runner.calls.isEmpty)
    }

    @Test func executeStreamsOneResultPerAction() async throws {
        let f = try ExecutorFixture()
        let object = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let outside = try f.home.file(f.home.o("file"))
        let plan = CleanPlan(actions: [f.action(object, ExecutorRules.delete), f.action(outside, ExecutorRules.delete)])
        let cleaner: any Cleaning = f.executor()

        var outcomes: [ActionOutcome] = []
        for await result in cleaner.execute(plan, dryRun: false) {
            outcomes.append(result.outcome)
        }

        #expect(outcomes == [.done, .refused(.outsideHome)])
        #expect(!f.exists(object))
        #expect(f.exists(outside))
    }
}

@Suite struct ActionLogTests {
    private func entry(_ rule: String) -> ActionLogEntry {
        ActionLogEntry(
            time: Date(timeIntervalSince1970: 1_800_000_000), actionID: UUID(), ruleID: rule, method: .delete,
            path: "~/Library/Caches/example", estimatedBytes: 5, bytes: 4, result: .done)
    }

    @Test func appendsOneJSONObjectPerLineAndReadsThemBack() throws {
        let f = try ExecutorFixture()
        #expect(try f.log.entries().isEmpty)
        let first = entry("a"), second = entry("b")

        try f.log.append(first)
        try f.log.append(second)

        #expect(try f.log.entries() == [first, second])
        let text = try String(contentsOf: f.log.fileURL, encoding: .utf8)
        #expect(text.hasSuffix("\n"))
        #expect(text.split(separator: "\n").count == 2)
        #expect(text.contains("\"time\":\"2027-01-15T08:00:00Z\""))
        #expect(text.contains("\"path\":\"~/Library/Caches/example\""))
        #expect(text.contains("\"method\":\"delete\""))
        #expect(text.contains("\"result\":\"done\""))
        let mode = try #require(try FileManager.default.attributesOfItem(atPath: f.log.fileURL.path)[.posixPermissions] as? NSNumber)
        #expect(mode.intValue == 0o600)
    }

    @Test func keepsExistingLinesAndSurvivesDamagedOnes() throws {
        let f = try ExecutorFixture()
        try f.log.append(entry("a"))
        let handle = try FileHandle(forWritingTo: f.log.fileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"truncated\":".utf8))
        try handle.close()

        try f.log.prepare()
        try f.log.append(entry("b"))

        #expect(try f.log.entries().map(\.ruleID) == ["a", "b"])
        #expect(try String(contentsOf: f.log.fileURL, encoding: .utf8).split(separator: "\n").count == 3)
    }

    @Test func reportsAnUnwritableLocation() throws {
        let f = try ExecutorFixture()
        let blocker = try f.home.file(f.home.base + "/blocked")
        let log = ActionLog(fileURL: URL(fileURLWithPath: blocker + "/actions.jsonl"))

        #expect(throws: ActionLogError.self) { try log.prepare() }
        #expect(throws: ActionLogError.self) { try log.append(entry("a")) }
    }

    @Test func defaultLocationIsTheLogsFolder() {
        let url = ActionLog.defaultFileURL(home: URL(fileURLWithPath: "/Users/example"))
        #expect(url.path == "/Users/example/Library/Logs/Fluff/actions.jsonl")
    }
}

@Suite struct ExecutorPlanBuilderTests {
    private func finding(_ rule: Rule, _ names: [String], bytes: Int64 = 30) -> Finding {
        let items = names.enumerated().map { index, name in
            Item(url: URL(fileURLWithPath: "/Users/example/" + name), bytes: Int64(index + 1), inode: UInt64(100 + index), modified: nil)
        }
        return Finding(rule: rule, items: items, bytes: bytes, lastUsed: nil, preselected: false)
    }

    @Test func listsEveryPathWithTheRuleMethod() {
        let output = ExecutorPlanBuilder(isToolInstalled: { _ in false })
            .plan(for: [finding(ExecutorRules.delete, ["a", "b"]), finding(ExecutorRules.trash, ["Models"])])

        #expect(output.unavailableRuleIDs.isEmpty)
        #expect(output.plan.actions.map(\.method) == [.delete, .delete, .trash])
        #expect(output.plan.actions.map(\.ruleID) == ["test.paths", "test.paths", "test.trash"])
        #expect(output.plan.actions.map(\.estimatedBytes) == [1, 2, 1])
        #expect(output.plan.actions.map(\.target) == [
            .path(URL(fileURLWithPath: "/Users/example/a"), inode: 100),
            .path(URL(fileURLWithPath: "/Users/example/b"), inode: 101),
            .path(URL(fileURLWithPath: "/Users/example/Models"), inode: 100),
        ])
    }

    @Test func usesTheCommandWhenTheToolIsInstalled() {
        let asked = LockedNames()
        let output = ExecutorPlanBuilder(isToolInstalled: { asked.add($0); return true })
            .plan(for: [finding(ExecutorRules.prune, ["cache"], bytes: 70)])

        #expect(asked.names == ["tool"])
        #expect(output.plan.actions.map(\.method) == [.command])
        #expect(output.plan.actions.map(\.target) == [.command(["tool", "prune", "--all"])])
        #expect(output.plan.actions.map(\.estimatedBytes) == [70])
    }

    @Test func fallsBackToPathsWhenTheToolIsMissing() {
        let builder = ExecutorPlanBuilder(isToolInstalled: { _ in false })
        let output = builder.plan(for: [finding(ExecutorRules.prune, ["cache"])])
        #expect(output.plan.actions.map(\.method) == [.delete])
        #expect(output.unavailableRuleIDs.isEmpty)

        let noFallback = Rules.make("test.no-fallback", Detect(kind: .command, command: ["tool", "df"]), remove: Removal(kind: .command, command: ["tool", "prune"]))
        let unavailable = builder.plan(for: [finding(noFallback, []), finding(ExecutorRules.prune, []), finding(ExecutorRules.delete, ["a"])])
        #expect(unavailable.unavailableRuleIDs == ["test.no-fallback", "test.prune"])
        #expect(unavailable.plan.actions.count == 1)
    }

    @Test func aBuiltPlanRunsThroughTheExecutor() async throws {
        let f = try ExecutorFixture()
        let path = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let item = Item(url: URL(fileURLWithPath: path), bytes: 1, inode: f.home.inode(path), modified: nil)
        let found = Finding(rule: ExecutorRules.delete, items: [item], bytes: 1, lastUsed: nil, preselected: true)

        let plan = ExecutorPlanBuilder(isToolInstalled: { _ in false }).plan(for: [found]).plan
        let report = await f.executor().run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [.done])
        #expect(!f.exists(path))
    }
}

private final class LockedNames: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var names: [String] { lock.withLock { stored } }
    func add(_ name: String) { lock.withLock { stored.append(name) } }
}
