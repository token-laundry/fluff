import Foundation
import Testing

@testable import FluffKit

@Suite struct ManualTrashProtectedReasonTests {
    @Test func protectedFoldersAreExplainedBeforeTheSheet() {
        let home = URL(fileURLWithPath: "/Users/example")
        func reason(_ path: String) -> String? {
            ManualTrash.protectedReason(for: home.appendingPathComponent(path), home: home)
        }
        // Inside, the folder itself, a folder that holds one, a .git folder.
        for path in ["Documents/report.pdf", "Desktop", "Pictures/2020/a.jpg", "Library", "work/app/.git/objects", "Downloads"] {
            #expect(reason(path) != nil, "\(path)")
        }
        for path in ["Movies/recording.mov", "work/app/build", "Downloads/installer.dmg", "Library/Caches/example"] {
            #expect(reason(path) == nil, "\(path)")
        }
        #expect(ManualTrash.protectedReason(for: URL(fileURLWithPath: "/tmp/x"), home: home) == nil)
    }
}

@Suite struct ManualTrashTests {
    private let home = URL(fileURLWithPath: "/Users/sample", isDirectory: true)

    private func item(_ path: String, inode: UInt64? = 7, bytes: Int64 = 500) -> Item {
        Item(url: URL(fileURLWithPath: path), bytes: bytes, inode: inode, modified: nil)
    }

    // MARK: - The rule

    @Test func patternNamesExactlyTheItem() {
        #expect(ManualTrash.pattern(for: URL(fileURLWithPath: "/Users/sample/Movies/old.mov"), home: home) == "~/Movies/old.mov")
        #expect(
            ManualTrash.pattern(for: URL(fileURLWithPath: "/Users/sample/Work/a*b/c?[1].zip"), home: home)
                == #"~/Work/a\*b/c\?\[1\].zip"#)
        #expect(ManualTrash.pattern(for: URL(fileURLWithPath: "/Users/sample/Movies/", isDirectory: true), home: home) == "~/Movies")
    }

    @Test func nothingOutsideHomeGetsAPattern() {
        #expect(ManualTrash.pattern(for: home, home: home) == nil)
        #expect(ManualTrash.pattern(for: URL(fileURLWithPath: "/Users/sample2/file"), home: home) == nil)
        #expect(ManualTrash.pattern(for: URL(fileURLWithPath: "/Users/other/file"), home: home) == nil)
        #expect(ManualTrash.pattern(for: URL(fileURLWithPath: "/etc/hosts"), home: home) == nil)
        #expect(ManualTrash.pattern(for: URL(fileURLWithPath: "/tmp/x"), home: URL(fileURLWithPath: "/")) == nil)
        #expect(ManualTrash.rule(for: [URL(fileURLWithPath: "/etc/hosts")], home: home) == nil)
    }

    @Test func ruleIsManualAndTrashOnly() throws {
        let rule = try #require(ManualTrash.rule(for: [URL(fileURLWithPath: "/Users/sample/Movies/old.mov")], home: home))
        #expect(rule.id == ManualTrash.ruleID)
        #expect(rule.tier == .manual)
        #expect(rule.remove == Removal(kind: .trash))
        #expect(rule.detect.kind == .paths)
        #expect(rule.detect.paths == ["~/Movies/old.mov"])
        #expect(rule.dataLoss == nil)
    }

    @Test func findingNeedsAnInodeAndAPlaceBelowHome() throws {
        let finding = try #require(ManualTrash.finding(for: item("/Users/sample/Movies/old.mov"), home: home))
        #expect(finding.items.count == 1)
        #expect(finding.bytes == 500)
        #expect(!finding.preselected)
        #expect(ManualTrash.finding(for: item("/Users/sample/Movies/old.mov", inode: nil), home: home) == nil)
        #expect(ManualTrash.finding(for: item("/Volumes/Other/file"), home: home) == nil)

        let plan = ExecutorPlanBuilder(isToolInstalled: { _ in false }).plan(for: [finding]).plan
        #expect(plan.actions.count == 1)
        #expect(plan.actions[0].method == .trash)
        #expect(plan.actions[0].ruleID == ManualTrash.ruleID)
        #expect(plan.actions[0].target == .path(URL(fileURLWithPath: "/Users/sample/Movies/old.mov"), inode: 7))
    }

    @Test func coveringRuleOnlyCountsManualTrashActions() {
        let url = URL(fileURLWithPath: "/Users/sample/Movies/old.mov")
        let other = URL(fileURLWithPath: "/Users/sample/Movies/other.mov")
        let plan = CleanPlan(actions: [
            CleanAction(ruleID: ManualTrash.ruleID, method: .trash, target: .path(url, inode: 1), estimatedBytes: 1),
            CleanAction(ruleID: ManualTrash.ruleID, method: .delete, target: .path(other, inode: 2), estimatedBytes: 1),
            CleanAction(ruleID: "test.paths", method: .trash, target: .path(other, inode: 2), estimatedBytes: 1),
            CleanAction(ruleID: ManualTrash.ruleID, method: .command, target: .command(["rm", "-rf", "x"]), estimatedBytes: 1),
        ])
        #expect(ManualTrash.rule(covering: plan, home: home)?.detect.paths == ["~/Movies/old.mov"])
        #expect(ManualTrash.rule(covering: CleanPlan(actions: Array(plan.actions.dropFirst())), home: home) == nil)
    }

    // MARK: - Through the executor, inside a temporary home

    private func runner(
        _ f: ExecutorFixture,
        baseInputs: @escaping ExecutorInputsLoader = { ExecutorInputs(rules: ExecutorRules.all, ignoreList: .empty) }
    ) -> ManualTrashExecutor {
        let safetyGuard = f.home.makeGuard()
        let log = f.log
        let trash = f.trash
        return ManualTrashExecutor(
            home: URL(fileURLWithPath: f.home.home, isDirectory: true),
            baseInputs: baseInputs,
            makeExecutor: { inputs in
                Executor(
                    safetyGuard: safetyGuard, inputs: inputs, log: log, trash: trash, runner: FakeRunner(),
                    capacity: ExecutorFakeCapacity([100]), commandTimeout: 30)
            }
        )
    }

    private func manualAction(_ f: ExecutorFixture, _ path: String, method: RemovalMethod = .trash) -> CleanAction {
        CleanAction(
            ruleID: ManualTrash.ruleID, method: method,
            target: .path(URL(fileURLWithPath: path), inode: f.home.inode(path)), estimatedBytes: 10)
    }

    @Test func trashesThePickedItemLogsItAndCanPutItBack() async throws {
        let f = try ExecutorFixture()
        let picked = try f.home.file(f.home.h("Movies/old/clip.mov"))
        let sibling = try f.home.file(f.home.h("Movies/old/keep.mov"))

        let report = await runner(f).run(CleanPlan(actions: [manualAction(f, picked)]), dryRun: false) { _ in }

        #expect(report.results.map(\.outcome) == [.done])
        #expect(!f.exists(picked))
        #expect(f.exists(sibling))
        #expect(f.trash.calls.count == 1)

        let entries = try f.log.entries()
        #expect(entries.map(\.ruleID) == [ManualTrash.ruleID])
        #expect(entries.map(\.method) == [.trash])
        #expect(entries.map(\.result) == [.done])
        let entry = try #require(entries.first)
        #expect(entry.isTrashed)

        try TrashRestorer(log: f.log).restore(entry)
        #expect(f.exists(picked))
    }

    @Test func dryRunChangesNothing() async throws {
        let f = try ExecutorFixture()
        let picked = try f.home.file(f.home.h("Movies/clip.mov"))
        let before = try f.snapshot()

        let report = await runner(f).run(CleanPlan(actions: [manualAction(f, picked)]), dryRun: true) { _ in }

        #expect(report.results.map(\.outcome) == [.done])
        #expect(try f.snapshot() == before)
        #expect(f.trash.calls.isEmpty)
        #expect(try f.log.entries().map(\.result) == [.planned])
    }

    @Test func guardStillRefusesProtectedAndChangedItems() async throws {
        let f = try ExecutorFixture()
        let document = try f.home.file(f.home.h("Documents/letter.txt"))
        let key = try f.home.file(f.home.h(".ssh/id_key"))
        let repository = try f.home.dir(f.home.h("Work/project"))
        try f.home.file(repository + "/.git/HEAD")
        let outside = try f.home.file(f.home.o("data/file"))
        let link = try f.home.link(f.home.h("Shortcuts"), to: f.home.o("data"))
        let changed = try f.home.file(f.home.h("Movies/changed.mov"))
        let stale = CleanAction(
            ruleID: ManualTrash.ruleID, method: .trash,
            target: .path(URL(fileURLWithPath: changed), inode: (f.home.inode(changed) ?? 0) &+ 1), estimatedBytes: 10)
        let before = try f.snapshot()

        let plan = CleanPlan(actions: [
            manualAction(f, document), manualAction(f, key), manualAction(f, repository),
            manualAction(f, outside), manualAction(f, link + "/file"), stale,
        ])
        let report = await runner(f).run(plan, dryRun: false) { _ in }

        #expect(
            report.results.map(\.outcome) == [
                .refused(.denylisted), .refused(.denylisted), .refused(.containsGitTrackedFiles),
                .refused(.outsideHome), .refused(.symlinkEscape), .refused(.identityChanged),
            ])
        #expect(try f.snapshot() == before)
        #expect(f.trash.calls.isEmpty)
        #expect(try f.log.entries().map(\.result) == Array(repeating: .refused, count: 6))
    }

    @Test func aManualActionCannotDeleteOrRunACommand() async throws {
        let f = try ExecutorFixture()
        let picked = try f.home.file(f.home.h("Movies/clip.mov"))
        let other = try f.home.file(f.home.h("Movies/other.mov"))
        let before = try f.snapshot()

        // One valid manual action puts the rule in the catalog. The others must still be refused.
        let plan = CleanPlan(actions: [
            manualAction(f, other, method: .delete),
            CleanAction(ruleID: ManualTrash.ruleID, method: .command, target: .command(["tool", "prune", "--all"]), estimatedBytes: 1),
            manualAction(f, picked),
        ])
        let report = await runner(f).run(plan, dryRun: true) { _ in }

        #expect(report.results.map(\.outcome) == [.refused(.outsideRuleRoot), .refused(.outsideRuleRoot), .done])
        #expect(try f.snapshot() == before)
    }

    @Test func aManualRuleDoesNotWidenACatalogRule() async throws {
        let f = try ExecutorFixture()
        let picked = try f.home.file(f.home.h("Movies/clip.mov"))
        let other = try f.home.file(f.home.h("Movies/other.mov"))
        let before = try f.snapshot()

        // A catalog rule aimed at a path only the manual rule covers is still outside its roots,
        // and a manual action for a path that is not in the plan as Trash has no root either.
        let plan = CleanPlan(actions: [
            manualAction(f, picked),
            f.action(other, ExecutorRules.trash),
        ])
        let report = await runner(f).run(plan, dryRun: true) { _ in }

        #expect(report.results.map(\.outcome) == [.done, .refused(.outsideRuleRoot)])
        #expect(try f.snapshot() == before)
    }

    @Test func plansWithoutManualActionsRunOnThePlainCatalog() async throws {
        let f = try ExecutorFixture()
        let model = try f.home.file(f.home.h("Models/big.bin"))
        let stray = try f.home.file(f.home.h("Movies/clip.mov"))
        let unknown = CleanAction(
            ruleID: "no.such.rule", method: .trash,
            target: .path(URL(fileURLWithPath: stray), inode: f.home.inode(stray)), estimatedBytes: 10)

        let report = await runner(f).run(CleanPlan(actions: [f.action(model, ExecutorRules.trash), unknown]), dryRun: false) { _ in }

        #expect(report.results.map(\.outcome) == [.done, .refused(.catalogUnavailable)])
        #expect(!f.exists(model))
        #expect(f.exists(stray))
    }

    @Test func refusesEverythingWhenTheCatalogCannotBeLoaded() async throws {
        let f = try ExecutorFixture()
        let picked = try f.home.file(f.home.h("Movies/clip.mov"))
        let runner = runner(f, baseInputs: { throw TestFailure() })

        let report = await runner.run(CleanPlan(actions: [manualAction(f, picked)]), dryRun: false) { _ in }

        #expect(report.results.map(\.outcome) == [.refused(.catalogUnavailable)])
        #expect(f.exists(picked))
    }
}

@MainActor
@Suite struct ManualTrashViewModelTests {
    typealias F = CleanUpFixtures

    private func item(_ relative: String, inode: UInt64? = 9) -> Item {
        Item(url: F.home.appendingPathComponent(relative), bytes: 4_000, inode: inode, modified: nil)
    }

    private func model(cleaner: CleanUpRecordingCleaner? = CleanUpRecordingCleaner()) -> CleanUpViewModel {
        let model = CleanUpViewModel(cleaner: cleaner, planBuilder: F.builder, home: F.home, ignoreRule: { _ in })
        model.setFindings([F.finding("cache"), F.finding("models", tier: .review)])
        return model
    }

    @Test func opensTheSheetWithOneTrashActionAndRunsOnlyAfterConfirm() async throws {
        let cleaner = CleanUpRecordingCleaner()
        let model = model(cleaner: cleaner)
        let picked = item("Movies/old.mov")

        #expect(model.canReviewManualTrash(picked))
        model.reviewManualTrash(picked)

        #expect(model.phase == .confirming)
        let sheet = try #require(model.confirmation)
        #expect(sheet.rows.count == 1)
        #expect(sheet.rows[0].action.method == .trash)
        #expect(sheet.rows[0].action.ruleID == ManualTrash.ruleID)
        #expect(sheet.rows[0].target == "~/Movies/old.mov")
        #expect(sheet.rows[0].ruleName == ManualTrash.ruleName)
        #expect(!sheet.requiresDataLossAcknowledgement)
        #expect(cleaner.plans.isEmpty, "opening the sheet must not run anything")

        model.confirm()
        await model.waitForRun()
        #expect(cleaner.plans == [sheet.plan])
        #expect(cleaner.dryRuns == [false])
        #expect(model.phase == .finished)

        model.dismissResults()
        #expect(model.phase == .choosing)
        #expect(model.findings.count == 2, "the Clean up list is not touched by a manual trash")
        #expect(model.selectedFindings.map(\.id) == ["cache"])
    }

    @Test func cancelRunsNothing() async {
        let cleaner = CleanUpRecordingCleaner()
        let model = model(cleaner: cleaner)
        model.reviewManualTrash(item("Movies/old.mov"))
        model.cancelReview()
        await model.waitForRun()
        #expect(model.phase == .choosing)
        #expect(model.confirmation == nil)
        #expect(cleaner.plans.isEmpty)
    }

    @Test func isNotOfferedWithoutACleanerAnInodeOrAPlaceBelowHome() {
        let withoutCleaner = model(cleaner: nil)
        #expect(!withoutCleaner.canReviewManualTrash(item("Movies/old.mov")))
        withoutCleaner.reviewManualTrash(item("Movies/old.mov"))
        #expect(withoutCleaner.phase == .choosing)

        let model = model()
        #expect(!model.canReviewManualTrash(item("Movies/old.mov", inode: nil)))
        let outside = Item(url: URL(fileURLWithPath: "/Volumes/Other/file"), bytes: 1, inode: 3, modified: nil)
        #expect(!model.canReviewManualTrash(outside))
        model.reviewManualTrash(outside)
        #expect(model.phase == .choosing)
        #expect(!model.canReviewManualTrash(Item(url: F.home, bytes: 1, inode: 3, modified: nil)))
    }

    @Test func isNotOfferedWhileAnotherPlanIsUp() {
        let model = model()
        model.review()
        #expect(model.phase == .confirming)
        let before = model.confirmation
        #expect(!model.canReviewManualTrash(item("Movies/old.mov")))
        model.reviewManualTrash(item("Movies/old.mov"))
        #expect(model.confirmation == before)
    }

    @Test func dataLossFindingsComeFirstOnTheSheet() throws {
        let model = CleanUpViewModel(
            cleaner: CleanUpRecordingCleaner(), planBuilder: F.builder, home: F.home, ignoreRule: { _ in })
        model.setFindings([F.finding("cache"), F.finding("models", tier: .review), F.volumes])
        model.setSelected(F.finding("models", tier: .review), true)
        model.setSelected(F.volumes, true)
        model.review()

        let sheet = try #require(model.confirmation)
        #expect(sheet.rows.map(\.findingID) == ["volumes", "cache", "models"])
        #expect(sheet.plan.actions.map(\.ruleID) == ["volumes", "cache", "models"])
        #expect(sheet.findingCount == 3)
    }

    @Test func footerWordsExplainTheActionCount() {
        #expect(CleanUpText.actionCountNote(findingCount: 8, actionCount: 8) == nil)
        #expect(CleanUpText.actionCountNote(findingCount: 0, actionCount: 0) == nil)
        #expect(
            CleanUpText.actionCountNote(findingCount: 8, actionCount: 9)
                == "9 actions: a finding with several paths gets one action per path.")
        #expect(
            CleanUpText.actionCountNote(findingCount: 2, actionCount: 1)
                == "1 action: a finding whose tool is not installed has nothing to run.")
        #expect(CleanUpText.reviewTitle(actionCount: 1, findingCount: 1) == "Review 1 action")
        #expect(CleanUpText.reviewTitle(actionCount: 9, findingCount: 8) == "Review 9 actions from 8 findings")
    }
}
