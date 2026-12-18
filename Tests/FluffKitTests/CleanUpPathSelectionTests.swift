import Foundation
import Testing

@testable import FluffKit

/// Ticking single paths inside a finding: only those are counted, planned and run.
@MainActor
@Suite struct CleanUpPathSelectionTests {
    typealias F = CleanUpFixtures

    private func model(_ findings: [Finding], cleaner: CleanUpRecordingCleaner = CleanUpRecordingCleaner()) -> CleanUpViewModel {
        let model = CleanUpViewModel(cleaner: cleaner, planBuilder: F.builder, home: F.home, ignoreRule: { _ in })
        model.setFindings(findings)
        return model
    }

    private func targets(_ plan: CleanPlan?) -> [String] {
        (plan?.actions ?? []).map { CleanUpText.target($0.target, home: F.home) }
    }

    @Test func tickingOnePathOfAnUntickedFindingPlansThatPathAlone() {
        let finding = F.finding("trees", tier: .review, bytes: 300, items: 3)
        let model = model([finding])
        #expect(model.canPickPaths(finding))
        #expect(model.totals.count == 0)

        model.setSelected(finding.items[1], in: finding, true)
        #expect(model.isSelected(finding))
        #expect(model.isPartlySelected(finding))
        #expect(model.isSelected(finding.items[1], in: finding))
        #expect(!model.isSelected(finding.items[0], in: finding))
        #expect(model.totals == CleanUpTotals(count: 1, bytes: 100))
        #expect(model.plannedActionCount == 1)

        model.review()
        #expect(targets(model.confirmation?.plan) == ["~/Library/Caches/trees/item-1"])
        #expect(model.confirmation?.estimatedBytes == 100)
    }

    @Test func untickingPathsOfATickedFindingLeavesThemOutAndTheLastOneUnticksIt() {
        let finding = F.finding("cache", bytes: 300, items: 3)
        let model = model([finding])
        #expect(model.plannedActionCount == 3)

        model.setSelected(finding.items[0], in: finding, false)
        #expect(model.isPartlySelected(finding))
        #expect(model.totals == CleanUpTotals(count: 1, bytes: 200))
        #expect(model.plannedActionCount == 2)

        model.setSelected(finding.items[1], in: finding, false)
        model.setSelected(finding.items[2], in: finding, false)
        #expect(!model.isSelected(finding))
        #expect(!model.isPartlySelected(finding))
        #expect(model.totals.count == 0)
        #expect(!model.canReview)
    }

    @Test func tickingTheFindingOrSelectAllBringsEveryPathBack() {
        let finding = F.finding("cache", bytes: 300, items: 3)
        let model = model([finding])
        model.setSelected(finding.items[0], in: finding, false)
        #expect(!model.isAllSelected(model.groups[0]), "a finding with a path left out is not all selected")

        model.setSelected(finding, true)
        #expect(!model.isPartlySelected(finding))
        #expect(model.plannedActionCount == 3)

        model.setSelected(finding.items[0], in: finding, false)
        model.setAll(in: model.groups[0], selected: true)
        #expect(model.isAllSelected(model.groups[0]))
        #expect(model.plannedActionCount == 3)
    }

    @Test func aFindingCleanedByOneCommandOrWithOnePathCannotBePicked() {
        let single = F.finding("single", items: 1)
        let command = F.finding(
            "tool", bytes: 300, items: 3, remove: Removal(kind: .command, command: ["tool", "clean"], fallback: .delete))
        let model = model([single, command])
        #expect(!model.canPickPaths(single))
        #expect(!model.canPickPaths(command))

        model.setSelected(command.items[0], in: command, false)
        #expect(!model.isPartlySelected(command), "the command removes everything, so no path can be left out")
        #expect(model.totals.bytes == 400)
    }

    @Test func aNewScanKeepsThePathChoiceAndDropsPathsThatAreGone() {
        let finding = F.finding("cache", bytes: 300, items: 3)
        let model = model([finding])
        model.setSelected(finding.items[0], in: finding, false)

        model.setFindings([finding])
        #expect(model.isPartlySelected(finding))
        #expect(model.plannedActionCount == 2)

        // The path that was left out is gone: the finding is ticked as a whole again.
        let smaller = finding.excluding([finding.items[0].id])
        model.setFindings([smaller])
        #expect(model.isSelected(smaller))
        #expect(!model.isPartlySelected(smaller))
        #expect(model.plannedActionCount == 2)

        // Only left out paths remain: nothing of the finding is ticked.
        model.setSelected(smaller.items[0], in: smaller, false)
        model.setFindings([smaller.excluding([smaller.items[1].id])])
        #expect(model.totals.count == 0)
    }

    @Test func aRunOfSomePathsKeepsTheFindingWithTheRest() async {
        let cleaner = CleanUpRecordingCleaner()
        let finding = F.finding("trees", tier: .review, bytes: 300, items: 3)
        let model = model([finding], cleaner: cleaner)
        var removed: Set<String> = []
        model.onFindingsRemoved = { removed.formUnion($0) }

        model.setSelected(finding.items[2], in: finding, true)
        model.review()
        model.confirm()
        await model.waitForRun()
        #expect(targets(cleaner.plans.first) == ["~/Library/Caches/trees/item-2"])

        model.dismissResults()
        #expect(removed.isEmpty, "the finding still has paths, so it is not reported as gone")
        #expect(model.findings.count == 1)
        #expect(model.findings[0].items.map(\.id) == [finding.items[0].id, finding.items[1].id])
        #expect(model.findings[0].bytes == 200)
        #expect(model.totals.count == 0, "what is left is not ticked")
    }

    @Test func excludingNothingReturnsTheSameFinding() {
        let finding = F.finding("cache", bytes: 301, items: 3)
        #expect(finding.excluding([]) == finding)
        #expect(finding.excluding(["/not/there"]) == finding)
        #expect(finding.excluding([finding.items[0].id]).bytes == 200)
    }
}
