import Foundation

/// How one rule's data changed over the recent history, to tell what keeps coming back.
public struct GrowthTrend: Sendable, Codable, Equatable, Identifiable {
    /// Rule id or path.
    public let id: String
    public let name: String
    /// Bytes at the newest sample.
    public let bytes: Int64
    /// Growth between the oldest and the newest sample of the window. Always positive.
    public let grownBytes: Int64
    /// Days between those two samples.
    public let days: Int
    /// Number of sample to sample steps in the window, and how many of them went up.
    public let steps: Int
    public let risingSteps: Int

    public init(id: String, name: String, bytes: Int64, grownBytes: Int64, days: Int, steps: Int, risingSteps: Int) {
        self.id = id
        self.name = name
        self.bytes = bytes
        self.grownBytes = grownBytes
        self.days = days
        self.steps = steps
        self.risingSteps = risingSteps
    }

    /// Growth scaled to one week.
    public var bytesPerWeek: Int64 {
        days > 0 ? Int64((Double(grownBytes) * 7 / Double(days)).rounded()) : grownBytes
    }

    /// True when it went up in at least three steps and in three out of four of all steps:
    /// it grows as a habit, not from one large download.
    public var isSteady: Bool {
        risingSteps >= GrowthTrends.steadyMinimumRises && risingSteps * 4 >= steps * 3
    }
}

/// Trends per rule over the last `window` days of history.
public enum GrowthTrends {
    public static let window = 30
    public static let defaultLimit = 5
    public static let steadyMinimumRises = 3

    /// Uses the samples that hold rule bytes, no older than `window` days before the newest.
    /// A rule missing from such a sample found nothing that day and counts as zero. Only rules
    /// that ended higher than they started are returned, largest growth first, ties by id.
    public static func compute(
        _ samples: [HistorySample],
        limit: Int = defaultLimit,
        name: (String) -> String = { $0 }
    ) -> [GrowthTrend] {
        let dated = samples
            .compactMap { s in s.dayNumber.map { (day: $0, rules: s.rules) } }
            .filter { !$0.rules.isEmpty }
            .sorted { $0.day < $1.day }
        guard let latest = dated.last else { return [] }
        let recent = dated.filter { $0.day >= latest.day - window }
        guard let first = recent.first, first.day < latest.day else { return [] }

        let ids = Set(recent.flatMap { $0.rules.keys })
        return ids.compactMap { id -> GrowthTrend? in
            let series = recent.map { $0.rules[id] ?? 0 }
            let grown = series[series.count - 1] - series[0]
            guard grown > 0 else { return nil }
            let rises = zip(series, series.dropFirst()).filter { $1 > $0 }.count
            return GrowthTrend(
                id: id, name: name(id), bytes: series[series.count - 1], grownBytes: grown,
                days: latest.day - first.day, steps: series.count - 1, risingSteps: rises)
        }
        .sorted { $0.grownBytes != $1.grownBytes ? $0.grownBytes > $1.grownBytes : $0.id < $1.id }
        .prefix(max(0, limit))
        .map { $0 }
    }
}

/// Words for a trend, the same in the app and anywhere else it is shown.
public enum GrowthText {
    public static func note(_ trend: GrowthTrend) -> String {
        let days = trend.days == 1 ? "1 day" : "\(trend.days) days"
        if trend.isSteady {
            return "Grows steadily, about \(ByteFormat.string(trend.bytesPerWeek)) a week over \(days)."
        }
        return "Up \(ByteFormat.string(trend.grownBytes)) over \(days)."
    }
}
