import Foundation
import Testing

@testable import FluffKit

@MainActor
@Suite struct CleanUpViewModelTests {
    typealias F = CleanUpFixtures

    private func model(
        _ findings: [Finding],
        cleaner: CleanUpRecordingCleaner? = CleanUpRecordingCleaner(),
        ignore: CleanUpIgnoreRecorder = CleanUpIgnoreRecorder()
    ) -> CleanUpViewModel {
        let model = CleanUpViewModel(cleaner: cleaner, planBuilder: F.builder, home: F.home, ignoreRule: ignore.add)
        model.setFindings(findings)
        return model
    }

    // MARK: - The destructive button

    @Test func refusesToPlanOrRunFromAScanOlderThanADay() async {
        let cleaner = CleanUpRecordingCleaner()
        let model = model([F.finding("cache")], cleaner: cleaner)
        let scanned = Date(timeIntervalSince1970: 1_000_000)
        var clock = scanned.addingTimeInterval(60)
        model.scannedAt = scanned
        model.now = { clock }
        #expect(!model.scanIsTooOld)
        #expect(model.canReview)

        // The sheet was opened in time and then left open past the limit.
        model.review()
        #expect(model.canConfirm)
        clock = scanned.addingTimeInterval(CleanUpViewModel.maxScanAge + 1)
        #expect(model.scanIsTooOld)
        #expect(!model.canConfirm)
        model.confirm()
        await model.waitForRun()
        #expect(cleaner.plans.isEmpty, "nothing runs from an old scan")

        model.cancelReview()
        #expect(!model.canReview)
        model.review()
        #expect(model.confirmation == nil)

        // A new scan makes it usable again.
        model.scannedAt = clock
        #expect(model.canReview)
    }

    @Test func findingOfARunningAppIsShownButNeitherCountedNorPlanned() async {
        let cleaner = CleanUpRecordingCleaner()
        let blockedFinding = F.finding("chat", bytes: 900)
        let free = F.finding("cache", bytes: 100)
        let model = model([blockedFinding, free], cleaner: cleaner)
        #expect(model.totals.bytes == 1000)

        let running = CleanUpRunningApps()
        running.apps = [RunningApp(bundleID: "com.example.chat", name: "Chat")]
        model.blockers = CleanUpBlockers(home: F.home, planBuilder: F.builder, runningApps: { running.apps })
        #expect(model.blocker(for: blockedFinding) == "Chat is running. Quit it to clean this.")
        #expect(model.blocker(for: free) == nil)
        #expect(model.totals.bytes == 100, "a blocked finding is not in the total")
        #expect(model.selectedFindings.map(\.id) == ["cache"])

        model.review()
        #expect(model.confirmation?.rows.map(\.findingID) == ["cache"])
        model.cancelReview()

        // Quit the app: the next look finds nothing in the way.
        running.apps = []
        model.refreshBlockers()
        #expect(model.blocker(for: blockedFinding) == nil)
        #expect(model.totals.bytes == 1000)
    }

    @Test func findingWhoseToolIsMissingIsBlocked() {
        let command = F.finding("tool-cache", remove: Removal(kind: .command, command: ["tool", "clean"]))
        let blockers = CleanUpBlockers(
            home: F.home, planBuilder: ExecutorPlanBuilder(isToolInstalled: { _ in false }), runningApps: { [] })
        #expect(blockers.reason(for: command) == "The tool that cleans this was not found on this Mac.")
        let present = CleanUpBlockers(
            home: F.home, planBuilder: ExecutorPlanBuilder(isToolInstalled: { _ in true }), runningApps: { [] })
        #expect(present.reason(for: command) == nil)
    }

    @Test func findingThatCanNeverBePlannedIsListedApartFromRunningApps() {
        let command = F.finding("tool-cache", remove: Removal(kind: .command, command: ["tool", "clean"]))
        let chat = F.finding("chat")
        let model = model([command, chat])
        model.blockers = CleanUpBlockers(
            home: F.home, planBuilder: ExecutorPlanBuilder(isToolInstalled: { _ in false }),
            runningApps: { [RunningApp(bundleID: nil, name: "chat")] })
        #expect(model.unplannable == ["tool-cache"], "a running app passes, a missing tool does not")
        #expect(Set(model.blocked.keys) == ["tool-cache", "chat"])
    }

    @Test func notCheckedLinesNameTheRuleAndTheReason() async throws {
        let rule = F.finding("docker").rule
        let lines = CleanUpText.notCheckedLines([
            UnavailableRule(rule: rule, reason: .commandFailed(exitCode: 1)),
            UnavailableRule(rule: rule, reason: .toolMissing("docker")),
        ])
        #expect(lines == ["\(rule.name): its command exited with code 1.", "\(rule.name): docker is not installed."])

        struct Plain: RuleMatching {
            func findings(in tree: SizeTree) async throws -> [Finding] { [] }
        }
        let tree = TreeBuilder.tree(home: F.home, sizes: [:])
        #expect(try await Plain().evaluate(tree).unavailable.isEmpty, "a matcher that reports none still works")
    }

    @Test func sheetGroupsActionsByWhatHappensWithDataLossFirst() {
        let trash = F.finding("models", tier: .review, items: 2, remove: Removal(kind: .trash))
        let model = model([F.finding("cache"), F.volumes, trash])
        model.setSelected(F.volumes, true)
        model.setSelected(trash, true)
        model.review()
        let sheet = try! #require(model.confirmation)
        #expect(sheet.groups.map(\.title) == ["Loses data for good", "Deleted for good", "Moved to the Trash"])
        #expect(sheet.groups.map(\.rows.count) == [1, 1, 2])
        #expect(sheet.groups.flatMap(\.rows).count == sheet.rows.count, "every action is in exactly one group")
        #expect(sheet.groups.map(\.estimatedBytes).reduce(0, +) == sheet.estimatedBytes)
    }

    @Test func destructiveButtonSaysWhatItDoes() {
        #expect(CleanUpText.runButtonTitle(methods: [.trash], actionCount: 1) == "Move 1 item to the Trash")
        #expect(CleanUpText.runButtonTitle(methods: [.delete], actionCount: 3) == "Delete 3 items")
        #expect(CleanUpText.runButtonTitle(methods: [.command], actionCount: 2) == "Run 2 commands")
        #expect(CleanUpText.runButtonTitle(methods: [.delete, .trash], actionCount: 5) == "Clean up with 5 actions")
    }

    @Test func xcodeOwnsItsDeveloperData() {
        let tokens = AppOwnership.ownerTokens(["Library", "Developer", "Xcode", "DerivedData"])
        #expect(AppOwnership.owns(RunningApp(bundleID: "com.apple.dt.Xcode", name: "Xcode"), tokens: tokens))
        #expect(!AppOwnership.owns(RunningApp(bundleID: "com.apple.Safari", name: "Safari"), tokens: tokens))
    }

    @Test func tellsItsOwnerWhenARunEndsSoFreeSpaceCanBeReadAgain() async {
        let cleaner = CleanUpRecordingCleaner()
        let model = model([F.finding("cache")], cleaner: cleaner)
        var finishedRuns = 0
        model.onRunFinished = { finishedRuns += 1 }
        model.review()
        #expect(finishedRuns == 0, "reviewing a plan runs nothing")
        model.confirm()
        await model.waitForRun()
        #expect(model.phase == .finished)
        #expect(finishedRuns == 1)
    }

    @Test func destructiveButtonIsDisabledUntilTheDataLossCheckboxIsTicked() async {
        let cleaner = CleanUpRecordingCleaner()
        let model = model([F.finding("cache"), F.volumes], cleaner: cleaner)
        model.setSelected(F.volumes, true)
        model.review()

        let sheet = try! #require(model.confirmation)
        #expect(sheet.requiresDataLossAcknowledgement)
        #expect(sheet.rows.map(\.dataLoss) == ["Everything in the volumes is gone.", nil], "data loss comes first")
        #expect(!sheet.canRun)
        #expect(!model.canConfirm)
        #expect(sheet.dataLossRuleNames == ["Name of volumes"])

        model.confirm()
        await model.waitForRun()
        #expect(cleaner.plans.isEmpty, "confirm must do nothing while the button is disabled")
        #expect(model.phase == .confirming)

        model.setAcknowledgedDataLoss(true)
        #expect(model.canConfirm)
        model.setAcknowledgedDataLoss(false)
        #expect(!model.canConfirm)

        model.setAcknowledgedDataLoss(true)
        model.confirm()
        await model.waitForRun()
        #expect(cleaner.plans.count == 1)
    }

    @Test func checkboxIsNotAskedForWithoutADataLossAction() {
        let model = model([F.finding("cache"), F.volumes])
        model.review()

        let sheet = try! #require(model.confirmation)
        #expect(!sheet.requiresDataLossAcknowledgement)
        #expect(sheet.canRun)
        #expect(model.canConfirm)
    }

    @Test func acknowledgementDoesNotCarryOverToTheNextSheet() {
        let model = model([F.volumes])
        model.setSelected(F.volumes, true)
        model.review()
        model.setAcknowledgedDataLoss(true)
        model.cancelReview()
        model.review()

        #expect(model.confirmation?.acknowledgedDataLoss == false)
        #expect(!model.canConfirm)
    }

    // MARK: - The plan

    @Test func sheetShowsExactlyThePlanTheCleanerReceives() async {
        let cleaner = CleanUpRecordingCleaner()
        let command = F.finding(
            "tool-cache", bytes: 70, remove: Removal(kind: .command, command: ["tool", "clean"], fallback: .delete))
        let trash = F.finding("models", tier: .review, bytes: 40, items: 2, remove: Removal(kind: .trash))
        let model = model([command, trash, F.finding("untouched", tier: .review)], cleaner: cleaner)
        model.setSelected(trash, true)
        model.review()

        let sheet = try! #require(model.confirmation)
        #expect(sheet.rows.map(\.methodTitle) == ["Command", "Trash", "Trash"])
        #expect(sheet.rows.map(\.target) == [
            "tool clean", "~/Library/Caches/models/item-0", "~/Library/Caches/models/item-1",
        ])
        #expect(sheet.rows.map(\.findingID) == ["tool-cache", "models", "models"])
        #expect(sheet.rows.map(\.action) == sheet.plan.actions)
        #expect(sheet.estimatedBytes == 110)

        model.confirm()
        await model.waitForRun()

        #expect(cleaner.plans == [sheet.plan])
        #expect(cleaner.dryRuns == [false])
        #expect(model.outcome?.rows.map(\.row) == sheet.rows)
    }

    @Test func nothingReachesTheCleanerWithoutTheConfirmationSheet() async {
        let cleaner = CleanUpRecordingCleaner()
        let cache = F.finding("cache")
        let model = model([cache, F.finding("other", tier: .review)], cleaner: cleaner)

        model.confirm()
        model.setSelected(cache, false)
        model.setSelected(cache, true)
        model.setAll(in: model.groups[1], selected: true)
        model.tierFilter = .safe
        model.setAcknowledgedDataLoss(true)
        model.stop()
        model.dismissResults()
        model.confirm()
        model.review()
        model.cancelReview()
        model.confirm()
        await model.waitForRun()

        #expect(cleaner.plans.isEmpty)
        #expect(model.phase == .choosing)
        #expect(model.confirmation == nil)
    }

    @Test func findingsHiddenByTheFilterAreNotPlanned() async {
        let cleaner = CleanUpRecordingCleaner()
        let safe = F.finding("safe", bytes: 10)
        let review = F.finding("review", tier: .review, bytes: 20)
        let model = model([safe, review], cleaner: cleaner)
        model.setSelected(review, true)
        #expect(model.totals == CleanUpTotals(count: 2, bytes: 30))
        #expect(model.plannedActionCount == 2)

        model.tierFilter = .review
        #expect(model.groups.map(\.tier) == [.review])
        #expect(model.totals == CleanUpTotals(count: 1, bytes: 20))
        #expect(model.plannedActionCount == 1)

        model.review()
        model.confirm()
        await model.waitForRun()
        #expect(cleaner.plans.first?.actions.map(\.ruleID) == ["review"])
    }

    @Test func reviewNeedsASelectionAndACleaner() {
        let nothing = model([F.finding("review", tier: .review)])
        #expect(!nothing.canReview)
        nothing.review()
        #expect(nothing.phase == .choosing)

        let noCleaner = model([F.finding("cache")], cleaner: nil)
        #expect(!noCleaner.canClean)
        #expect(!noCleaner.canReview)
        noCleaner.review()
        #expect(noCleaner.confirmation == nil)
    }

    @Test func aRuleWithoutItsToolIsListedAsLeftOut() {
        let builder = ExecutorPlanBuilder(isToolInstalled: { _ in false })
        let sheet = CleanUpConfirmation(findings: [F.finding("cache"), F.volumes], builder: builder, home: F.home)

        #expect(sheet.plan.actions.map(\.ruleID) == ["cache"])
        #expect(sheet.unavailableRuleNames == ["Name of volumes"])
        #expect(!sheet.requiresDataLossAcknowledgement)

        let empty = CleanUpConfirmation(findings: [F.volumes], builder: builder, home: F.home)
        #expect(!empty.canRun, "an empty plan can never be run")
    }

    @Test func selectionCannotChangeWhileTheSheetIsUp() {
        let cache = F.finding("cache")
        let model = model([cache])
        model.review()
        model.setSelected(cache, false)

        #expect(model.isSelected(cache))
    }

    // MARK: - Results

    @Test func resultsListEveryActionAndTheTwoTotals() async {
        let cleaner = CleanUpRecordingCleaner(outcomes: ["busy": .refused(.owningAppRunning)])
        let done = F.finding("done", bytes: 50)
        let busy = F.finding("busy", bytes: 30)
        let trashed = F.finding("trashed", tier: .review, bytes: 20, remove: Removal(kind: .trash))
        let model = model([done, busy, trashed], cleaner: cleaner)
        model.setSelected(trashed, true)
        var removed: Set<String> = []
        model.onFindingsRemoved = { removed.formUnion($0) }

        model.review()
        model.confirm()
        #expect(model.phase == .running)
        await model.waitForRun()

        #expect(model.phase == .finished)
        let outcome = try! #require(model.outcome)
        #expect(outcome.rows.map(\.outcome) == [.done, .refused(.owningAppRunning), .done])
        #expect(outcome.freedNow == 50)
        #expect(outcome.movedToTrash == 20)
        #expect(outcome.doneCount == 2)
        #expect(outcome.problemCount == 1)
        #expect(model.completedCount == 3)
        #expect(removed.isEmpty, "findings stay until the results are dismissed")

        model.dismissResults()
        #expect(model.phase == .choosing)
        #expect(model.findings.map(\.id) == ["busy"], "a finding that was not cleaned stays in the list")
        #expect(removed == ["done", "trashed"])
        #expect(model.isSelected(busy))
    }

    @Test func aStoppedRunShowsTheActionsThatDidNotRun() async {
        let cleaner = CleanUpRecordingCleaner(limit: 1)
        let model = model([F.finding("a", bytes: 9), F.finding("b", bytes: 5)], cleaner: cleaner)
        model.review()
        model.confirm()
        await model.waitForRun()

        let outcome = try! #require(model.outcome)
        #expect(outcome.rows.map(\.outcome) == [.done, nil])
        #expect(outcome.resolvedFindingIDs == ["a"])
    }

    @Test func cleaningOneFindingOfARuleKeepsTheOther() async {
        let stale = F.finding("node", bytes: 300, variant: "stale")
        let fresh = F.finding("node", bytes: 200, preselected: false, variant: "fresh")
        let cleaner = CleanUpRecordingCleaner()
        let model = model([stale, fresh], cleaner: cleaner)
        #expect(model.isSelected(stale))
        #expect(!model.isSelected(fresh))

        model.review()
        #expect(model.confirmation?.rows.map(\.target) == ["~/Library/Caches/node/stale-0"])
        #expect(model.confirmation?.rows.map(\.ruleName) == ["Name of node (stale)"])
        model.confirm()
        await model.waitForRun()
        model.dismissResults()

        #expect(model.findings.map(\.id) == ["node#fresh"])
        #expect(!model.isSelected(fresh))
    }

    @Test func aFindingIsResolvedOnlyWhenAllItsActionsAreDone() {
        let finding = F.finding("many", items: 2)
        let sheet = CleanUpConfirmation(findings: [finding], builder: F.builder, home: F.home)
        let results = [
            ActionResult(action: sheet.plan.actions[0], outcome: .done),
            ActionResult(action: sheet.plan.actions[1], outcome: .failed("no")),
        ]
        let outcome = CleanUpOutcome(
            confirmation: sheet, report: ExecutorReport(results: results, dryRun: false, freedNow: nil, movedToTrash: 0))

        #expect(outcome.resolvedFindingIDs.isEmpty)
        #expect(outcome.freedNow == nil)
    }

    // MARK: - Never suggest this

    @Test func ignoringWritesTheRuleAndDropsEveryFindingOfIt() {
        let recorder = CleanUpIgnoreRecorder()
        let stale = F.finding("node", variant: "stale")
        let fresh = F.finding("node", preselected: false, variant: "fresh")
        let model = model([stale, fresh, F.finding("cache")], ignore: recorder)
        var removed: Set<String> = []
        model.onFindingsRemoved = { removed.formUnion($0) }

        model.ignore(fresh)

        #expect(recorder.ruleIDs == ["node"])
        #expect(model.findings.map(\.id) == ["cache"])
        #expect(removed == ["node#stale", "node#fresh"])
        #expect(model.ignoreError == nil)
    }

    @Test func aFailedIgnoreKeepsTheFindingAndSaysSo() {
        let cache = F.finding("cache")
        let model = model([cache], ignore: CleanUpIgnoreRecorder(failing: true))

        model.ignore(cache)

        #expect(model.findings.map(\.id) == ["cache"])
        #expect(model.ignoreError?.contains("Name of cache") == true)
        model.clearIgnoreError()
        #expect(model.ignoreError == nil)
    }

    @Test func trashPermissionErrorsPointToFullDiskAccess() {
        let underlying = NSError(domain: NSOSStatusErrorDomain, code: -5000)
        let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: [NSUnderlyingErrorKey: underlying])
        #expect(TrashFailure.message(for: denied) == TrashFailure.permissionDenied)
        let wrapped = NSError(domain: "x", code: 1, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))])
        #expect(TrashFailure.message(for: wrapped) == TrashFailure.permissionDenied)
        #expect(TrashFailure.message(for: NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)) == TrashFailure.other)
    }

    @Test func otherAppsContainersAreBlockedWithoutFullDiskAccess() {
        let home = URL(fileURLWithPath: "/Users/example")
        let rule = Rule(
            id: "t.orphan", name: "Orphans", category: .leftovers, tier: .review, detect: Detect(kind: .orphan),
            remove: Removal(kind: .trash), why: "w", restore: "r")
        func finding(_ paths: [String]) -> Finding {
            let items = paths.map { Item(url: home.appendingPathComponent($0), bytes: 10, inode: 1, modified: nil) }
            return Finding(rule: rule, items: items, bytes: 10, lastUsed: nil, preselected: false)
        }
        func blockers(_ status: FullDiskAccessStatus) -> CleanUpBlockers {
            CleanUpBlockers(home: home, runningApps: { [] }, fullDiskAccess: { status })
        }
        let containers = finding(["Library/Containers/com.example.app", "Library/Group Containers/group.example"])
        #expect(blockers(.notGranted).reason(for: containers) == CleanUpBlockers.needsFullDiskAccess)
        #expect(blockers(.granted).reason(for: containers) == nil)
        #expect(blockers(.unknown).reason(for: containers) == nil)
        // One item outside the protected folders can still be cleaned, so the finding stays selectable.
        #expect(blockers(.notGranted).reason(for: finding(["Library/Containers/com.example.app", "Library/Caches/com.example.app"])) == nil)
    }
}
