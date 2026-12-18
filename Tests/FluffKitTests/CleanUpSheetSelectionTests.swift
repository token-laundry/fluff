import Foundation
import Testing

@testable import FluffKit

/// Unticking single actions on the confirmation sheet: they stay listed and do not run.
@MainActor
@Suite struct CleanUpSheetSelectionTests {
    typealias F = CleanUpFixtures

    private func model(_ findings: [Finding], cleaner: CleanUpRecordingCleaner = CleanUpRecordingCleaner()) -> CleanUpViewModel {
        let model = CleanUpViewModel(cleaner: cleaner, planBuilder: F.builder, home: F.home, ignoreRule: { _ in })
        model.setFindings(findings)
        return model
    }

    @Test func anUntickedActionIsListedButNeitherCountedNorRun() async throws {
        let cleaner = CleanUpRecordingCleaner()
        let finding = F.finding("cache", bytes: 300, items: 3)
        let model = model([finding], cleaner: cleaner)
        model.review()
        let rows = try #require(model.confirmation?.rows)
        #expect(rows.count == 3)

        model.setIncluded(rows[1], false)
        let confirmation = try #require(model.confirmation)
        #expect(confirmation.rows.count == 3, "the row stays on the sheet")
        #expect(!confirmation.isIncluded(rows[1]))
        #expect(confirmation.plan.actions.map(\.id) == [rows[0].id, rows[2].id])
        #expect(confirmation.estimatedBytes == 200)

        model.confirm()
        await model.waitForRun()
        #expect(cleaner.plans.first?.actions.map(\.id) == [rows[0].id, rows[2].id])
        #expect(model.outcome?.rows.map(\.id) == [rows[0].id, rows[2].id], "the results list only what ran")

        model.dismissResults()
        #expect(model.findings.count == 1, "the finding stays with the path that was left out")
        #expect(model.findings[0].items.map(\.id) == [finding.items[1].id])
        #expect(model.totals.count == 0)
    }

    @Test func withNothingTickedTheRunButtonIsOff() throws {
        let model = model([F.finding("cache")])
        model.review()
        let row = try #require(model.confirmation?.rows.first)
        model.setIncluded(row, false)
        #expect(!model.canConfirm)
        model.setIncluded(row, true)
        #expect(model.canConfirm)
    }

    @Test func theDataLossBoxFollowsTheTickedActions() throws {
        let safe = F.finding("cache")
        let model = model([safe, F.volumes])
        model.setSelected(F.volumes, true)
        model.review()
        let lossy = try #require(model.confirmation?.rows.first { $0.dataLoss != nil })
        #expect(model.confirmation?.requiresDataLossAcknowledgement == true)
        #expect(!model.canConfirm)

        // Without the action that loses data there is nothing to acknowledge.
        model.setIncluded(lossy, false)
        #expect(model.confirmation?.requiresDataLossAcknowledgement == false)
        #expect(model.confirmation?.dataLossRuleNames.isEmpty == true)
        #expect(model.canConfirm)

        // Ticking it again asks again, also when the box was ticked before.
        model.setIncluded(lossy, true)
        model.setAcknowledgedDataLoss(true)
        #expect(model.canConfirm)
        model.setIncluded(lossy, false)
        model.setIncluded(lossy, true)
        #expect(model.confirmation?.acknowledgedDataLoss == false)
        #expect(!model.canConfirm)
    }

    @Test func allActionsAreTickedAndUntickedAtOnce() throws {
        let model = model([F.finding("cache", bytes: 300, items: 3), F.volumes])
        model.setSelected(F.volumes, true)
        model.review()
        #expect(model.confirmation?.allIncluded == true)

        model.setAllIncluded(false)
        #expect(model.confirmation?.plan.actions.isEmpty == true)
        #expect(model.confirmation?.allIncluded == false)
        #expect(!model.canConfirm)

        // One back by hand, then the rest at once.
        let first = try #require(model.confirmation?.rows.first { $0.dataLoss == nil })
        model.setIncluded(first, true)
        model.setAcknowledgedDataLoss(true)
        #expect(model.canConfirm)
        model.setAllIncluded(true)
        #expect(model.confirmation?.allIncluded == true)
        #expect(model.confirmation?.acknowledgedDataLoss == false, "a data loss action came back")
        #expect(!model.canConfirm)
    }

    @Test func rowsCannotBeChangedOutsideTheSheet() async throws {
        let cleaner = CleanUpRecordingCleaner()
        let model = model([F.finding("cache", bytes: 200, items: 2)], cleaner: cleaner)
        model.review()
        let rows = try #require(model.confirmation?.rows)
        model.confirm()
        model.setIncluded(rows[0], false)
        await model.waitForRun()
        #expect(cleaner.plans.first?.actions.count == 2, "a run that started is not changed")
        #expect(model.confirmation?.skipped.isEmpty == true)
    }
}
