import Foundation
import Testing

@testable import FluffKit

/// Builds findings for the Overview summary tests. Only tier, category and bytes matter here.
enum OverviewSummaryFixture {
    static func finding(
        _ id: String,
        tier: Tier,
        category: RuleCategory = .apps,
        bytes: Int64
    ) -> Finding {
        Finding(
            rule: Rule(
                id: id,
                name: id,
                category: category,
                tier: tier,
                detect: Detect(kind: .paths, paths: ["~/Library/Caches/\(id)"]),
                remove: Removal(kind: .delete),
                why: "Test fixture.",
                restore: "Test fixture."
            ),
            items: [],
            bytes: bytes,
            lastUsed: nil,
            preselected: false
        )
    }
}

@Suite struct OverviewUsageSegmentTests {
    @Test func partsAddUpToTotal() {
        let s = OverviewSummary.usageSegments(total: 500, free: 72, safe: 19, review: 100)
        #expect(s == UsageSegments(total: 500, otherUsed: 309, safe: 19, review: 100, free: 72))
        #expect(s.otherUsed + s.safe + s.review + s.free == s.total)
        #expect(s.used == 428)
    }

    @Test func reviewIsTrimmedWhenFindingsExceedUsedSpace() {
        let s = OverviewSummary.usageSegments(total: 100, free: 40, safe: 50, review: 30)
        #expect(s.safe == 50)
        #expect(s.review == 10)
        #expect(s.otherUsed == 0)
        #expect(s.free == 40)
    }

    @Test func safeIsClampedToUsedSpace() {
        let s = OverviewSummary.usageSegments(total: 100, free: 90, safe: 50, review: 5)
        #expect(s.safe == 10)
        #expect(s.review == 0)
        #expect(s.otherUsed == 0)
    }

    @Test func freeIsClampedToVolume() {
        let over = OverviewSummary.usageSegments(total: 100, free: 150, safe: 0, review: 0)
        #expect(over.free == 100)
        #expect(over.used == 0)
        let negative = OverviewSummary.usageSegments(total: 100, free: -5, safe: -3, review: 0)
        #expect(negative.free == 0)
        #expect(negative.safe == 0)
        #expect(negative.otherUsed == 100)
    }

    @Test func emptyVolumeHasZeroFractions() {
        let s = OverviewSummary.usageSegments(total: 0, free: 0, safe: 10, review: 10)
        #expect(s == UsageSegments(total: 0, otherUsed: 0, safe: 0, review: 0, free: 0))
        #expect(s.fraction(10) == 0)
    }

    @Test func fractionIsShareOfTotal() {
        let s = OverviewSummary.usageSegments(total: 200, free: 50, safe: 0, review: 0)
        #expect(s.fraction(50) == 0.25)
        #expect(s.fraction(400) == 1)
    }
}

@Suite struct OverviewTierTotalTests {
    @Test func sumsSafeAndReviewAndSkipsManual() {
        let findings = [
            OverviewSummaryFixture.finding("a", tier: .safe, bytes: 10),
            OverviewSummaryFixture.finding("b", tier: .safe, bytes: 5),
            OverviewSummaryFixture.finding("c", tier: .review, bytes: 7),
            OverviewSummaryFixture.finding("d", tier: .manual, bytes: 1_000),
        ]
        let totals = OverviewSummary.tierTotals(findings)
        #expect(totals == TierTotals(safe: 15, review: 7, safeCount: 2, reviewCount: 1))
    }

    @Test func noFindingsIsZero() {
        #expect(OverviewSummary.tierTotals([]) == TierTotals(safe: 0, review: 0, safeCount: 0, reviewCount: 0))
    }
}

@Suite struct OverviewCategoryShareTests {
    @Test func groupsRuleCategoriesAndAddsOther() {
        let findings = [
            OverviewSummaryFixture.finding("go", tier: .safe, category: .languages, bytes: 14),
            OverviewSummaryFixture.finding("brew", tier: .safe, category: .packageManagers, bytes: 2),
            OverviewSummaryFixture.finding("models", tier: .review, category: .ai, bytes: 18),
            OverviewSummaryFixture.finding("browser", tier: .safe, category: .browsers, bytes: 3),
        ]
        let shares = OverviewSummary.categoryShares(findings: findings, scannedBytes: 100)
        #expect(shares == [
            CategoryShare(category: .apps, bytes: 3),
            CategoryShare(category: .developer, bytes: 16),
            CategoryShare(category: .ai, bytes: 18),
            CategoryShare(category: .other, bytes: 63),
        ])
    }

    @Test func otherNeverGoesBelowZero() {
        let findings = [OverviewSummaryFixture.finding("big", tier: .review, category: .containers, bytes: 50)]
        let shares = OverviewSummary.categoryShares(findings: findings, scannedBytes: 20)
        #expect(shares == [CategoryShare(category: .containers, bytes: 50)])
    }

    @Test func everyRuleCategoryHasAGroup() {
        for category in RuleCategory.allCases {
            #expect(OverviewCategory(category) != .other)
        }
    }
}

@Suite struct OverviewTextTests {
    @Test(arguments: [
        (Optional<Int>.none, Optional<String>.none),
        (0, "Full within a day at this pace"),
        (1, "Full in about 1 day at this pace"),
        (24, "Full in about 24 days at this pace"),
    ])
    func forecast(days: Int?, expected: String?) {
        #expect(OverviewSummary.forecastText(days: days) == expected)
    }

    @Test func freeLine() {
        #expect(OverviewSummary.freeText(free: 72_000_000_000, total: 500_000_000_000) == "72.0 GB free of 500 GB")
    }

    @Test func usageDescriptionWithFindings() {
        let s = OverviewSummary.usageSegments(
            total: 500_000_000_000, free: 72_000_000_000, safe: 18_900_000_000, review: 100_400_000_000
        )
        #expect(
            OverviewSummary.usageDescription(s, findingsKnown: true)
                == "428 GB used, of which 18.9 GB is safe to clean and 100 GB needs review. 72.0 GB free of 500 GB."
        )
    }

    @Test func usageDescriptionWithoutFindings() {
        let s = OverviewSummary.usageSegments(total: 500_000_000_000, free: 72_000_000_000, safe: 0, review: 0)
        #expect(OverviewSummary.usageDescription(s, findingsKnown: false) == "428 GB used. 72.0 GB free of 500 GB.")
    }
}
