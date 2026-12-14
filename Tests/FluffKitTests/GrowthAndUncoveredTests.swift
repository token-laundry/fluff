import Foundation
import Testing

@testable import FluffKit

@Suite struct GrowthTrendsTests {
    private func sample(_ day: Int, _ rules: [String: Int64]) -> HistorySample {
        HistorySample(day: String(format: "2026-03-%02d", day), free: 1, rules: rules)
    }

    @Test func steadyGrowthIsToldApartFromOneJump() {
        let samples = [
            sample(1, ["docker": 100, "models": 100, "cache": 500]),
            sample(8, ["docker": 200, "models": 100, "cache": 400]),
            sample(15, ["docker": 300, "models": 900, "cache": 300]),
            sample(22, ["docker": 400, "models": 900, "cache": 200]),
            sample(29, ["docker": 520, "models": 900]),
        ]
        let trends = GrowthTrends.compute(samples, name: { $0.uppercased() })
        #expect(trends.map(\.id) == ["models", "docker"], "largest growth first, shrinking rules left out")

        let docker = trends[1]
        #expect(docker.name == "DOCKER")
        #expect(docker.grownBytes == 420)
        #expect(docker.bytes == 520)
        #expect(docker.days == 28)
        #expect(docker.steps == 4)
        #expect(docker.risingSteps == 4)
        #expect(docker.isSteady)
        #expect(docker.bytesPerWeek == 105)

        let models = trends[0]
        #expect(models.risingSteps == 1)
        #expect(!models.isSteady, "one large download is not a habit")
    }

    @Test func needsTwoDaysWithRuleBytesAndIgnoresOldHistory() {
        #expect(GrowthTrends.compute([]).isEmpty)
        #expect(GrowthTrends.compute([sample(1, ["a": 1])]).isEmpty)
        // A sample without rule bytes is a free space sample only and is not a step.
        #expect(GrowthTrends.compute([sample(1, ["a": 1]), sample(2, [:])]).isEmpty)

        let old = HistorySample(day: "2025-01-01", free: 1, rules: ["a": 1])
        let trends = GrowthTrends.compute([old, sample(10, ["a": 50]), sample(20, ["a": 80])])
        #expect(trends.first?.grownBytes == 30, "the baseline is inside the window, not a year back")
        #expect(trends.first?.days == 10)
    }

    @Test func aRuleThatAppearsCountsFromZero() {
        let trends = GrowthTrends.compute([sample(1, ["a": 10]), sample(5, ["a": 10, "new": 70])])
        #expect(trends.map(\.id) == ["new"])
        #expect(trends.first?.grownBytes == 70)
    }

    @Test func wordsSayHabitOrAmount() {
        let steady = GrowthTrend(id: "a", name: "A", bytes: 0, grownBytes: 4_000_000_000, days: 28, steps: 4, risingSteps: 4)
        #expect(GrowthText.note(steady) == "Grows steadily, about \(ByteFormat.string(1_000_000_000)) a week over 28 days.")
        let once = GrowthTrend(id: "b", name: "B", bytes: 0, grownBytes: 4_000_000_000, days: 1, steps: 1, risingSteps: 1)
        #expect(GrowthText.note(once) == "Up \(ByteFormat.string(4_000_000_000)) over 1 day.")
    }

    @Test func statusJSONCarriesTheTrends() {
        let trend = GrowthTrend(id: "a", name: "A", bytes: 9, grownBytes: 7, days: 7, steps: 3, risingSteps: 3)
        let report = HealthReport(
            state: .healthy, total: 10, free: 5, purgeable: 0, forecastDays: nil, smart: .verified,
            localSnapshotCount: 0, topGrowers: [], trends: [trend])
        let trends = CLIJSON.status(report)["trends"] as? [[String: Any]]
        #expect(trends?.first?["steady"] as? Bool == true)
        #expect(trends?.first?["bytesPerWeek"] as? Int64 == 7)
    }
}

@Suite struct UncoveredSpaceTests {
    let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)

    private func finding(_ paths: [String]) -> Finding {
        let rule = Rule(
            id: "t.rule", name: "Rule", category: .apps, tier: .safe, detect: Detect(kind: .paths, paths: ["~/x"]),
            remove: Removal(kind: .delete), why: "w", restore: "r")
        let items = paths.map { Item(url: home.appendingPathComponent($0), bytes: 1, inode: 1, modified: nil) }
        return Finding(rule: rule, items: items, bytes: 1, lastUsed: nil, preselected: true)
    }

    private func paths(_ items: [UncoveredItem]) -> [String] {
        items.map { String($0.url.path.dropFirst(home.path.count + 1)) }
    }

    @Test func listsTheLargestThingsNoRuleMatched() {
        let gb: Int64 = 1 << 30
        let tree = TreeBuilder.tree(
            home: home,
            sizes: [
                "Library/Caches/matched/blob": 40 * gb,
                "Library/Caches/other/blob": 6 * gb,
                "Library/Application Support/Big/data/a": 30 * gb,
                "Library/Application Support/Big/data/b": 5 * gb,
                "Movies/recording.mov": 20 * gb,
                "Documents/tiny.txt": 1024,
            ])
        let items = UncoveredSpace.largest(in: tree, findings: [finding(["Library/Caches/matched"])])
        // Named three levels down, not as "Library". The matched cache and the tiny file are left out.
        #expect(paths(items) == ["Library/Application Support/Big", "Movies/recording.mov", "Library/Caches/other"])
        #expect(items[0].bytes == 35 * gb)
        #expect(items[0].isDirectory)
    }

    @Test func aFolderThatHoldsAMatchIsOpenedInsteadOfListedWhole() {
        let gb: Int64 = 1 << 30
        let tree = TreeBuilder.tree(
            home: home,
            sizes: [
                "Library/Application Support/App/Cache/blob": 10 * gb,
                "Library/Application Support/App/Data/db": 8 * gb,
            ])
        let items = UncoveredSpace.largest(in: tree, findings: [finding(["Library/Application Support/App/Cache"])])
        #expect(paths(items) == ["Library/Application Support/App/Data"])
        #expect(UncoveredSpace.largest(in: tree, findings: [finding(["Library/Application Support/App"])]).isEmpty)
    }

    @Test func respectsTheLimit() {
        let gb: Int64 = 1 << 30
        let sizes = Dictionary(uniqueKeysWithValues: (1...9).map { ("Movies/clip-\($0).mov", Int64($0) * gb) })
        let items = UncoveredSpace.largest(in: TreeBuilder.tree(home: home, sizes: sizes), findings: [], limit: 3)
        #expect(paths(items) == ["Movies/clip-9.mov", "Movies/clip-8.mov", "Movies/clip-7.mov"])
    }
}
