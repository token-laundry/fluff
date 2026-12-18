import Foundation

/// How far back the History charts look.
public enum HistoryRange: String, Sendable, CaseIterable, Identifiable {
    case month
    case quarter
    case all

    public var id: String { rawValue }

    /// Number of days shown, counting today. Nil shows everything.
    public var days: Int? {
        switch self {
        case .month: 30
        case .quarter: 90
        case .all: nil
        }
    }

    public var title: String {
        switch self {
        case .month: "30 days"
        case .quarter: "90 days"
        case .all: "All"
        }
    }
}

/// One day on the free space chart.
public struct HistoryFreePoint: Sendable, Equatable, Identifiable {
    public var id: String { day }
    /// Local calendar day, `yyyy-MM-dd`.
    public let day: String
    /// Noon of that day in the calendar the points were built with.
    public let date: Date
    public let free: Int64

    public init(day: String, date: Date, free: Int64) {
        self.day = day
        self.date = date
        self.free = free
    }
}

/// One category on one day of the stacked chart.
public struct HistoryCategoryPoint: Sendable, Equatable, Identifiable {
    public var id: String { "\(day)/\(category.rawValue)" }
    public let day: String
    public let date: Date
    public let category: OverviewCategory
    public let bytes: Int64

    public init(day: String, date: Date, category: OverviewCategory, bytes: Int64) {
        self.day = day
        self.date = date
        self.category = category
        self.bytes = bytes
    }
}

/// Turns history samples into what the History charts draw. Pure: no file access.
public enum HistoryCharts {
    /// The free space point nearest in time to `date`, for the value shown under the pointer.
    /// Nil without points. Of two equally near points the earlier one wins.
    public static func nearestFree(_ points: [HistoryFreePoint], to date: Date) -> HistoryFreePoint? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// Every category point of the day nearest in time to `date`, in the order given, which
    /// is the order the chart stacks them in, bottom first.
    public static func nearestDay(_ points: [HistoryCategoryPoint], to date: Date) -> [HistoryCategoryPoint] {
        guard let near = points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) })
        else { return [] }
        return points.filter { $0.day == near.day }
    }

    /// The category whose band of the stacked chart holds the height `bytes` on one day.
    /// `day` is that day's points, bottom first. Nil below zero and above the stack.
    public static func category(atStackedBytes bytes: Double, in day: [HistoryCategoryPoint]) -> OverviewCategory? {
        guard bytes >= 0 else { return nil }
        var top = 0.0
        for point in day where point.bytes > 0 {
            top += Double(point.bytes)
            if bytes <= top { return point.category }
        }
        return nil
    }

    /// Free bytes below which the disk is Tight: under 20% of the disk or under 50 GB,
    /// whichever is more (section 6 of docs/design.md). Nil when the disk size is not known.
    public static func tightThreshold(total: Int64) -> Int64? {
        guard total > 0 else { return nil }
        // Smallest free value that is not below 20%: ceil(total / 5).
        let fifth = total / 5 + (total % 5 == 0 ? 0 : 1)
        return max(fifth, 50 * HealthThresholds.gigabyte)
    }

    /// The samples inside `range`, counted back from `today` (`yyyy-MM-dd`). Samples dated
    /// after today are kept: a clock change must not hide data.
    public static func window(_ samples: [HistorySample], range: HistoryRange, today: String) -> [HistorySample] {
        guard let days = range.days, let todayNumber = HistoryDay.number(of: today) else { return samples }
        let first = todayNumber - (days - 1)
        return samples.filter { ($0.dayNumber ?? Int.min) >= first }
    }

    /// One point per sample, oldest first.
    public static func freePoints(_ samples: [HistorySample], calendar: Calendar = .current) -> [HistoryFreePoint] {
        sorted(samples).compactMap { sample in
            date(of: sample.day, calendar: calendar).map {
                HistoryFreePoint(day: sample.day, date: $0, free: max(0, sample.free))
            }
        }
    }

    /// Bytes per category for every day a scan recorded rule bytes, oldest first.
    ///
    /// `category` maps a history key to its group. Keys it does not know (folder paths, rules
    /// that left the catalog) are left out, so a folder is never counted on top of the rules
    /// inside it. Every category that shows up on any day gets a point on every scan day, with
    /// zero where it had nothing, so the stacked areas stay aligned.
    public static func categoryPoints(
        _ samples: [HistorySample],
        calendar: Calendar = .current,
        category: (String) -> OverviewCategory?
    ) -> [HistoryCategoryPoint] {
        var perDay: [(day: String, date: Date, bytes: [OverviewCategory: Int64])] = []
        var seen: Set<OverviewCategory> = []
        for sample in sorted(samples) where !sample.rules.isEmpty {
            guard let date = date(of: sample.day, calendar: calendar) else { continue }
            var bytes: [OverviewCategory: Int64] = [:]
            for (key, value) in sample.rules where value > 0 {
                guard let group = category(key) else { continue }
                bytes[group, default: 0] += value
            }
            guard !bytes.isEmpty else { continue }
            seen.formUnion(bytes.keys)
            perDay.append((sample.day, date, bytes))
        }
        let categories = OverviewCategory.allCases.filter(seen.contains)
        return perDay.flatMap { entry in
            categories.map {
                HistoryCategoryPoint(day: entry.day, date: entry.date, category: $0, bytes: entry.bytes[$0] ?? 0)
            }
        }
    }

    /// Number of different days in `points`.
    public static func dayCount(_ points: [HistoryCategoryPoint]) -> Int {
        Set(points.map(\.day)).count
    }

    /// How free space moved between the first and the last point, in plain words.
    /// Nil with fewer than two points.
    public static func changeText(_ points: [HistoryFreePoint]) -> String? {
        guard let first = points.first, let last = points.last, first.day != last.day,
            let from = HistoryDay.number(of: first.day), let to = HistoryDay.number(of: last.day)
        else { return nil }
        let span = to - from
        let period = span == 1 ? "1 day" : "\(span) days"
        let change = last.free - first.free
        if change == 0 { return "No change in \(period)." }
        let amount = ByteFormat.string(abs(change))
        return change < 0 ? "Down \(amount) in \(period)." : "Up \(amount) in \(period)."
    }

    /// The chart read out loud: where free space is now, how it moved, and the Tight line.
    public static func freeDescription(_ points: [HistoryFreePoint], tightThreshold: Int64?) -> String {
        guard let last = points.last else { return "No history yet." }
        var parts = ["\(ByteFormat.string(last.free)) free on the last day."]
        if let change = changeText(points) { parts.append(change) }
        if let tightThreshold {
            parts.append("Tight below \(ByteFormat.string(tightThreshold)).")
        }
        return parts.joined(separator: " ")
    }

    /// Noon of a `yyyy-MM-dd` day in `calendar`. Noon keeps the point on its own day when the
    /// chart is drawn in a time zone with daylight saving changes.
    public static func date(of day: String, calendar: Calendar = .current) -> Date? {
        guard HistoryDay.number(of: day) != nil else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    private static func sorted(_ samples: [HistorySample]) -> [HistorySample] {
        samples.filter { $0.dayNumber != nil }.sorted { ($0.dayNumber ?? 0) < ($1.dayNumber ?? 0) }
    }
}
