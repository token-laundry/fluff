import Foundation

/// Builds the `HealthReport` for the boot volume.
///
/// Each report records today's free bytes in the history if today has no sample yet.
/// Rule bytes are added by the caller after a scan with `recordScan(ruleBytes:)`.
public struct HealthReporter: HealthReporting {
    private let volume: URL
    private let capacityReader: VolumeCapacityReading
    private let runner: any CommandRunning
    private let history: HistoryStore
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let growerName: @Sendable (String) -> String

    public init(
        volume: URL = URL(fileURLWithPath: "/"),
        capacityReader: VolumeCapacityReading = VolumeInfo(),
        runner: any CommandRunning = ProcessCommandRunner(),
        history: HistoryStore,
        now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current,
        growerName: @escaping @Sendable (String) -> String = { $0 }
    ) {
        self.volume = volume
        self.capacityReader = capacityReader
        self.runner = runner
        self.history = history
        self.now = now
        self.calendar = calendar
        self.growerName = growerName
    }

    /// A reporter that names growers by their rule's name in the bundled catalog. A key the
    /// catalog does not know, such as a folder path, is shown as it is.
    public static func named(history: HistoryStore) -> HealthReporter {
        HealthReporter(history: history, growerName: growerName(among: (try? RuleCatalog.bundled().rules) ?? []))
    }

    /// Turns a history key into what the growth lists show: the name of the rule with that
    /// id, or the key itself.
    static func growerName(among rules: [Rule]) -> @Sendable (String) -> String {
        let names = Dictionary(rules.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return { names[$0] ?? $0 }
    }

    public func report() async throws -> HealthReport {
        let capacity = try capacityReader.capacity(of: volume)
        async let smart = SmartStatusReader(runner: runner).status(for: volume.path)
        async let snapshots = LocalSnapshots.list(volume: volume.path, runner: runner)

        let today = HistoryDay.string(for: now(), calendar: calendar)
        var samples = (try? history.load()) ?? []
        if !samples.contains(where: { $0.day == today }) {
            let sample = HistorySample(day: today, free: capacity.available)
            // History is best effort. A read-only or full disk must not break the report.
            if (try? history.append(sample)) != nil {
                samples.append(sample)
            }
        }

        return HealthReport(
            state: HealthThresholds.state(free: capacity.available, total: capacity.total),
            total: capacity.total,
            free: capacity.available,
            purgeable: capacity.purgeable,
            forecastDays: Forecast.daysUntilFull(samples, currentFree: capacity.available),
            smart: await smart,
            localSnapshotCount: await snapshots.count,
            topGrowers: TopGrowers.compute(samples, name: growerName),
            trends: GrowthTrends.compute(samples, name: growerName)
        )
    }

    /// Names of local Time Machine snapshots on the volume. Informational.
    public func localSnapshotNames() async -> [String] {
        await LocalSnapshots.list(volume: volume.path, runner: runner)
    }

    /// Records bytes per rule id or folder after a scan, with the current free bytes.
    public func recordScan(ruleBytes: [String: Int64]) throws {
        let capacity = try capacityReader.capacity(of: volume)
        try history.append(
            HistorySample(
                day: HistoryDay.string(for: now(), calendar: calendar),
                free: capacity.available,
                rules: ruleBytes
            )
        )
    }
}
