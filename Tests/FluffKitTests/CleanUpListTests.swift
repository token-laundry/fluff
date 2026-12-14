import Foundation
import Testing

@testable import FluffKit

@Suite struct CleanUpListTests {
    typealias F = CleanUpFixtures

    // MARK: - Groups and filter

    @Test func groupsAreSafeFirstAndLargestFirst() {
        let findings = [
            F.finding("review-small", tier: .review, bytes: 10),
            F.finding("safe-small", bytes: 5),
            F.finding("review-big", tier: .review, bytes: 500),
            F.finding("safe-big", bytes: 50),
        ]
        let groups = CleanUpList.groups(findings)

        #expect(groups.map(\.tier) == [.safe, .review])
        #expect(groups[0].findings.map(\.id) == ["safe-big", "safe-small"])
        #expect(groups[1].findings.map(\.id) == ["review-big", "review-small"])
        #expect(groups[0].bytes == 55)
    }

    @Test func manualFindingsAreNeverListed() {
        let findings = [F.finding("mine", tier: .manual), F.finding("cache")]

        #expect(CleanUpList.visible(findings).map(\.id) == ["cache"])
        #expect(CleanUpList.groups(findings, filter: .manual).isEmpty)
    }

    @Test func filterKeepsOneTier() {
        let findings = [F.finding("a"), F.finding("b", tier: .review)]

        #expect(CleanUpList.visible(findings, filter: .safe).map(\.id) == ["a"])
        #expect(CleanUpList.visible(findings, filter: .review).map(\.id) == ["b"])
        #expect(CleanUpList.visible(findings, filter: nil).map(\.id) == ["a", "b"])
        #expect(CleanUpList.groups([F.finding("a")], filter: .review).isEmpty)
    }

    @Test func twoFindingsOfOneRuleAreSeparateRows() {
        let stale = F.finding("node", bytes: 300, variant: "stale")
        let fresh = F.finding("node", bytes: 200, preselected: false, variant: "fresh")

        #expect(CleanUpList.visible([fresh, stale]).map(\.id) == ["node#stale", "node#fresh"])
        #expect(CleanUpText.title(fresh) == "Name of node (fresh)")
        #expect(CleanUpText.title(F.finding("plain")) == "Name of plain")
    }

    // MARK: - Selection

    @Test func onlyPreselectedFindingsStartTicked() {
        let findings = [
            F.finding("safe"),
            F.finding("review", tier: .review),
            F.finding("node", variant: "stale"),
            F.finding("node", preselected: false, variant: "fresh"),
            F.volumes,
            F.finding("mine", tier: .manual, preselected: true),
        ]
        let selection = CleanUpSelection(findings: findings)

        #expect(selection.selected == ["safe", "node#stale"])
    }

    @Test func aDataLossFindingIsNeverPreselected() {
        let risky = Finding(
            rule: F.rule("risky", tier: .review, dataLoss: "Gone."), items: [], bytes: 10, lastUsed: nil, preselected: true
        )

        #expect(CleanUpSelection(findings: [risky]).selected.isEmpty)
    }

    @Test func aNewScanKeepsTheUsersChoices() {
        let safe = F.finding("safe")
        let review = F.finding("review", tier: .review)
        var selection = CleanUpSelection(findings: [safe, review])
        selection.set("safe", selected: false)
        selection.set("review", selected: true)

        selection.reconcile(with: [safe, review, F.finding("new")])
        #expect(selection.selected == ["review", "new"])

        selection.reconcile(with: [safe])
        #expect(selection.selected.isEmpty, "a finding that is gone leaves the selection")
    }

    @Test func anIdThatWasNeverOfferedCannotBeTicked() {
        var selection = CleanUpSelection(findings: [F.finding("safe"), F.finding("mine", tier: .manual)])
        selection.set("unknown", selected: true)
        selection.set("mine", selected: true)

        #expect(selection.selected == ["safe"])
    }

    @Test func totalsCountOnlyTickedFindingsInTheGivenList() {
        let a = F.finding("a", bytes: 100)
        let b = F.finding("b", bytes: 30)
        let c = F.finding("c", tier: .review, bytes: 7)
        var selection = CleanUpSelection(findings: [a, b, c])
        #expect(selection.totals(in: [a, b, c]) == CleanUpTotals(count: 2, bytes: 130))

        selection.setAll([a, b, c], selected: true)
        #expect(selection.totals(in: [a, b, c]) == CleanUpTotals(count: 3, bytes: 137))
        #expect(selection.totals(in: [c]) == CleanUpTotals(count: 1, bytes: 7))
        #expect(selection.containsAll([a, b, c]))

        selection.setAll([a, b, c], selected: false)
        #expect(selection.totals(in: [a, b, c]) == CleanUpTotals(count: 0, bytes: 0))
        #expect(!selection.containsAll([]))
    }

    // MARK: - Text

    @Test func lastUsedText() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

        #expect(CleanUpText.lastUsed(nil, now: now) == nil)
        #expect(CleanUpText.lastUsed(ago(0.2), now: now) == "Used today")
        #expect(CleanUpText.lastUsed(ago(-3), now: now) == "Used today")
        #expect(CleanUpText.lastUsed(ago(1.5), now: now) == "Used yesterday")
        #expect(CleanUpText.lastUsed(ago(12), now: now) == "Used 12 days ago")
        #expect(CleanUpText.lastUsed(ago(95), now: now) == "Used 3 months ago")
        #expect(CleanUpText.lastUsed(ago(800), now: now) == "Used 2 years ago")
    }

    @Test func pathsAreShownRelativeToHome() {
        let home = F.home
        #expect(CleanUpText.displayPath(home.appendingPathComponent("Library/Caches/x"), home: home) == "~/Library/Caches/x")
        #expect(CleanUpText.displayPath(home, home: home) == "~")
        #expect(CleanUpText.displayPath(URL(fileURLWithPath: "/Users/sample2/x"), home: home) == "/Users/sample2/x")
        #expect(CleanUpText.target(.command(["tool", "prune", "--all"]), home: home) == "tool prune --all")
    }

    @Test func summaryAndButtonText() {
        #expect(CleanUpText.selectionSummary(CleanUpTotals(count: 0, bytes: 0)) == "Nothing selected")
        #expect(CleanUpText.selectionSummary(CleanUpTotals(count: 1, bytes: 1_700_000_000)) == "1 finding selected, 1.7 GB")
        #expect(CleanUpText.selectionSummary(CleanUpTotals(count: 2, bytes: 15_700_000_000)) == "2 findings selected, 15.7 GB")
        #expect(CleanUpText.reviewButtonTitle(actionCount: 1) == "Review 1 action")
        #expect(CleanUpText.reviewButtonTitle(actionCount: 4) == "Review 4 actions")
    }

    @Test func everyOutcomeHasText() {
        #expect(CleanUpText.outcome(.done, method: .trash) == "Moved to the Trash.")
        #expect(CleanUpText.outcome(nil, method: .delete).hasPrefix("Not run"))
        #expect(CleanUpText.outcome(.failed("tool exited with code 1"), method: .command) == "Failed: tool exited with code 1.")
        for reason in RefusalReason.allCases {
            #expect(CleanUpText.outcome(.refused(reason), method: .delete).hasPrefix("Skipped: "))
        }
    }
}
