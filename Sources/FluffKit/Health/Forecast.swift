import Foundation

/// Days until the disk is full, from a linear fit over recent daily samples.
public enum Forecast {
    public static let window = 14
    public static let minimumSamples = 7
    /// A decline slower than this many bytes per day counts as flat.
    public static let flatBytesPerDay: Double = 1_000_000

    /// Least squares fit of free bytes against day number over the last `window` samples.
    /// Nil with fewer than `minimumSamples` samples, or when the trend is flat or rising.
    /// `currentFree` defaults to the free bytes of the newest sample.
    public static func daysUntilFull(_ samples: [HistorySample], currentFree: Int64? = nil) -> Int? {
        let points = samples
            .compactMap { sample in sample.dayNumber.map { (x: Double($0), y: Double(sample.free)) } }
            .sorted { $0.x < $1.x }
            .suffix(window)
        guard points.count >= minimumSamples else { return nil }

        let n = Double(points.count)
        let meanX = points.reduce(0) { $0 + $1.x } / n
        let meanY = points.reduce(0) { $0 + $1.y } / n
        var sxx = 0.0
        var sxy = 0.0
        for p in points {
            sxx += (p.x - meanX) * (p.x - meanX)
            sxy += (p.x - meanX) * (p.y - meanY)
        }
        guard sxx > 0 else { return nil }
        let slope = sxy / sxx
        guard slope < -flatBytesPerDay else { return nil }

        let free = Double(max(0, currentFree ?? Int64(points.last!.y)))
        let days = free / -slope
        guard days.isFinite, days < Double(Int.max) else { return nil }
        return Int(days.rounded(.down))
    }
}

/// Rules and folders that grew most over the last 7 days of history.
public enum TopGrowers {
    public static let period = 7
    public static let defaultLimit = 5

    /// Compares the newest sample with the oldest sample no more than `period` days before it.
    /// Ids missing from the baseline count from zero. Only positive growth is returned,
    /// largest first, ties broken by id. `name` maps an id to a display name.
    public static func compute(
        _ samples: [HistorySample],
        limit: Int = defaultLimit,
        name: (String) -> String = { $0 }
    ) -> [Grower] {
        let dated = samples
            .compactMap { s in s.dayNumber.map { (day: $0, sample: s) } }
            .filter { !$0.sample.rules.isEmpty }
            .sorted { $0.day < $1.day }
        guard let latest = dated.last else { return [] }
        let cutoff = latest.day - period
        guard let baseline = dated.first(where: { $0.day >= cutoff }), baseline.day < latest.day else {
            return []
        }
        return latest.sample.rules
            .compactMap { id, bytes -> Grower? in
                let grown = bytes - (baseline.sample.rules[id] ?? 0)
                return grown > 0 ? Grower(id: id, name: name(id), grownBytes: grown) : nil
            }
            .sorted { $0.grownBytes != $1.grownBytes ? $0.grownBytes > $1.grownBytes : $0.id < $1.id }
            .prefix(max(0, limit))
            .map { $0 }
    }
}
