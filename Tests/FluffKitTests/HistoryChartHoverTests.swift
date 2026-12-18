import Foundation
import Testing

@testable import FluffKit

/// What the History charts show under the pointer.
@Suite struct HistoryChartHoverTests {
    private func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400) }

    private func free(_ day: Int, _ bytes: Int64) -> HistoryFreePoint {
        HistoryFreePoint(day: "day-\(day)", date: date(day), free: bytes)
    }

    private func category(_ day: Int, _ category: OverviewCategory, _ bytes: Int64) -> HistoryCategoryPoint {
        HistoryCategoryPoint(day: "day-\(day)", date: date(day), category: category, bytes: bytes)
    }

    @Test func theNearestFreePointIsPickedAndTheEarlierOneOnATie() {
        let points = [free(1, 10), free(2, 20), free(4, 40)]
        #expect(HistoryCharts.nearestFree(points, to: date(2).addingTimeInterval(3_600))?.day == "day-2")
        #expect(HistoryCharts.nearestFree(points, to: date(0))?.day == "day-1")
        #expect(HistoryCharts.nearestFree(points, to: date(9))?.day == "day-4")
        #expect(HistoryCharts.nearestFree(points, to: date(3))?.day == "day-2", "half way: the earlier point")
        #expect(HistoryCharts.nearestFree([], to: date(1)) == nil)
    }

    @Test func theNearestDayReturnsAllItsCategoriesInOrder() {
        let points = [
            category(1, .apps, 5), category(1, .developer, 7),
            category(3, .apps, 6), category(3, .developer, 8),
        ]
        let day = HistoryCharts.nearestDay(points, to: date(3).addingTimeInterval(-60))
        #expect(day.map(\.day) == ["day-3", "day-3"])
        #expect(day.map(\.category) == [.apps, .developer])
        #expect(HistoryCharts.nearestDay([], to: date(1)).isEmpty)
    }

    @Test func theBandUnderAHeightIsFoundBottomFirst() {
        let day = [category(1, .apps, 10), category(1, .developer, 0), category(1, .ai, 30), category(1, .system, 5)]
        #expect(HistoryCharts.category(atStackedBytes: 0, in: day) == .apps)
        #expect(HistoryCharts.category(atStackedBytes: 10, in: day) == .apps)
        #expect(HistoryCharts.category(atStackedBytes: 10.5, in: day) == .ai, "an empty category has no band")
        #expect(HistoryCharts.category(atStackedBytes: 40, in: day) == .ai)
        #expect(HistoryCharts.category(atStackedBytes: 44, in: day) == .system)
        #expect(HistoryCharts.category(atStackedBytes: 46, in: day) == nil, "above the stack")
        #expect(HistoryCharts.category(atStackedBytes: -1, in: day) == nil)
        #expect(HistoryCharts.category(atStackedBytes: 1, in: []) == nil)
    }
}
