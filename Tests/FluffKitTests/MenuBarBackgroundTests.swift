import Foundation
import Testing

@testable import FluffKit

private let gb: Int64 = 1_000_000_000

@Suite struct NotificationPolicyTests {
    private func decide(
        enabled: Bool = true,
        state: HealthState = .healthy,
        growers: [Grower] = [],
        forecastDays: Int? = nil,
        today: Int = 100,
        memory: NotificationMemory = NotificationMemory()
    ) -> NotificationDecision {
        NotificationPolicy.decide(
            enabled: enabled, state: state, free: 40 * gb, growers: growers, forecastDays: forecastDays, today: today, memory: memory)
    }

    @Test func firstCheckOnlyRecordsTheState() {
        let decision = decide(state: .critical)
        #expect(decision.notifications.isEmpty)
        #expect(decision.memory.lastState == .critical)
    }

    @Test(arguments: [
        (HealthState.healthy, HealthState.tight),
        (.healthy, .critical),
        (.tight, .critical),
    ])
    func worseningNotifies(from: HealthState, to: HealthState) {
        let decision = decide(state: to, memory: NotificationMemory(lastState: from))
        #expect(decision.notifications == [.stateChanged(to: to, free: 40 * gb)])
        #expect(decision.memory.lastState == to)
        #expect(decision.memory.stateNotified == to)
        #expect(decision.memory.stateNotifiedDay == 100)
    }

    @Test(arguments: [
        (HealthState.healthy, HealthState.healthy),
        (.tight, .tight),
        (.critical, .critical),
        (.critical, .tight),
        (.critical, .healthy),
        (.tight, .healthy),
    ])
    func sameOrBetterStateIsSilent(from: HealthState, to: HealthState) {
        let decision = decide(state: to, memory: NotificationMemory(lastState: from))
        #expect(decision.notifications.isEmpty)
        #expect(decision.memory.lastState == to)
    }

    @Test func disabledPostsNothingButStillRecordsTheState() {
        let big = Grower(id: "a", name: "A", grownBytes: 50 * gb)
        let decision = decide(
            enabled: false, state: .critical, growers: [big], memory: NotificationMemory(lastState: .healthy))
        #expect(decision.notifications.isEmpty)
        #expect(decision.memory.lastState == .critical)
        #expect(decision.memory.growthNotifiedDay.isEmpty)

        // Switching notifications on later does not announce the old change.
        let later = decide(enabled: true, state: .critical, memory: decision.memory)
        #expect(later.notifications.isEmpty)
    }

    @Test func flappingAroundAThresholdNotifiesOncePerDay() {
        var memory = NotificationMemory(lastState: .healthy)
        var posted = 0
        for state in [HealthState.tight, .healthy, .tight, .healthy, .tight] {
            let decision = decide(state: state, memory: memory)
            posted += decision.notifications.count
            memory = decision.memory
        }
        #expect(posted == 1)

        memory = decide(state: .healthy, today: 101, memory: memory).memory
        #expect(decide(state: .tight, today: 101, memory: memory).notifications.count == 1)
    }

    @Test func escalationOnTheSameDayStillNotifies() {
        let tight = decide(state: .tight, memory: NotificationMemory(lastState: .healthy))
        let critical = decide(state: .critical, memory: tight.memory)
        #expect(critical.notifications == [.stateChanged(to: .critical, free: 40 * gb)])
    }

    @Test func aForecastWithinTheWarningDaysIsAnnouncedOncePerQuietPeriod() {
        let limit = NotificationPolicy.forecastWarningDays
        #expect(decide(forecastDays: nil).notifications.isEmpty)
        #expect(decide(forecastDays: limit + 1).notifications.isEmpty)

        let first = decide(forecastDays: limit, today: 100)
        #expect(first.notifications == [.fillingUp(days: limit, free: 40 * gb)])
        for day in 100..<(100 + NotificationPolicy.forecastQuietDays) {
            #expect(decide(forecastDays: 3, today: day, memory: first.memory).notifications.isEmpty)
        }
        let after = decide(forecastDays: 3, today: 100 + NotificationPolicy.forecastQuietDays, memory: first.memory)
        #expect(after.notifications == [.fillingUp(days: 3, free: 40 * gb)])
    }

    @Test func theForecastStaysSilentWhenOffCriticalOrNextToAStateChange() {
        #expect(decide(enabled: false, forecastDays: 5).notifications.isEmpty)
        #expect(decide(enabled: false, forecastDays: 5).memory.forecastNotifiedDay == nil)
        #expect(decide(state: .critical, forecastDays: 5, memory: NotificationMemory(lastState: .critical)).notifications.isEmpty)

        let change = decide(state: .tight, forecastDays: 5, memory: NotificationMemory(lastState: .healthy))
        #expect(change.notifications == [.stateChanged(to: .tight, free: 40 * gb)])
        // The forecast follows at the next check, not together with the state change.
        #expect(decide(state: .tight, forecastDays: 5, memory: change.memory).notifications == [.fillingUp(days: 5, free: 40 * gb)])
    }

    @Test func forecastTextAndMemoryRoundTrip() throws {
        #expect(DiskNotification.fillingUp(days: 9, free: 40 * gb).title == "Disk full in about 9 days")
        #expect(DiskNotification.fillingUp(days: 0, free: 40 * gb).title == "Disk full in about a day")
        #expect(DiskNotification.fillingUp(days: 9, free: 40 * gb).identifier == "fluff.forecast")
        let memory = NotificationMemory(forecastNotifiedDay: 42)
        #expect(try JSONDecoder().decode(NotificationMemory.self, from: JSONEncoder().encode(memory)) == memory)
        #expect(try JSONDecoder().decode(NotificationMemory.self, from: Data("{}".utf8)).forecastNotifiedDay == nil)
    }

    @Test func growthNeedsMoreThanTheThreshold() {
        let growers = [
            Grower(id: "over", name: "Over", grownBytes: NotificationPolicy.growthThresholdBytes + 1),
            Grower(id: "exact", name: "Exact", grownBytes: NotificationPolicy.growthThresholdBytes),
            Grower(id: "small", name: "Small", grownBytes: gb),
        ]
        let decision = decide(growers: growers)
        #expect(
            decision.notifications == [
                .growth(id: "over", name: "Over", grownBytes: NotificationPolicy.growthThresholdBytes + 1)
            ])
        #expect(decision.memory.growthNotifiedDay == ["over": 100])
    }

    @Test func growthIsAnnouncedOncePerQuietPeriod() {
        let growers = [Grower(id: "a", name: "A", grownBytes: 12 * gb)]
        let first = decide(growers: growers, today: 100)
        #expect(first.notifications.count == 1)
        for day in 100..<(100 + NotificationPolicy.growthQuietDays) {
            #expect(decide(growers: growers, today: day, memory: first.memory).notifications.isEmpty)
        }
        let after = decide(growers: growers, today: 100 + NotificationPolicy.growthQuietDays, memory: first.memory)
        #expect(after.notifications.count == 1)
        #expect(after.memory.growthNotifiedDay == ["a": 100 + NotificationPolicy.growthQuietDays])
    }

    @Test func oldGrowthMemoryIsPruned() {
        let memory = NotificationMemory(growthNotifiedDay: ["old": 10, "recent": 98, "future": 500])
        #expect(decide(today: 100, memory: memory).memory.growthNotifiedDay == ["recent": 98])
    }

    @Test func stateAndGrowthCanArriveTogether() {
        let decision = decide(
            state: .tight,
            growers: [Grower(id: "a", name: "A", grownBytes: 11 * gb), Grower(id: "b", name: "B", grownBytes: 20 * gb)],
            memory: NotificationMemory(lastState: .healthy))
        #expect(decision.notifications.count == 3)
        #expect(Set(decision.notifications.map(\.identifier)).count == 3)
    }

    @Test func textIsComputedFromTheValues() {
        let state = DiskNotification.stateChanged(to: .critical, free: 15 * gb)
        #expect(state.title == "Disk space is critical")
        #expect(state.body.contains(ByteFormat.string(15 * gb)))
        #expect(DiskNotification.stateChanged(to: .tight, free: gb).title == "Disk space is getting tight")

        let growth = DiskNotification.growth(id: "x", name: "Build cache", grownBytes: 12 * gb)
        #expect(growth.title == "Build cache grew by \(ByteFormat.string(12 * gb))")
        #expect(growth.body.contains("\(TopGrowers.period) days"))
        #expect(growth.identifier == "fluff.growth.x")
    }
}

@Suite struct BackgroundScanScheduleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    /// 2026-01-15 12:00 UTC.
    private let noon = Date(timeIntervalSince1970: 1_768_478_400)

    private func due(success: TimeInterval?, attempt: TimeInterval?) -> Bool {
        BackgroundScanSchedule.isQuickScanDue(
            lastSuccess: success.map { noon.addingTimeInterval($0) },
            lastAttempt: attempt.map { noon.addingTimeInterval($0) },
            now: noon,
            calendar: calendar)
    }

    @Test func dueWhenNeverScanned() {
        #expect(due(success: nil, attempt: nil))
    }

    @Test func notDueAgainOnTheSameDay() {
        #expect(!due(success: -3600, attempt: -3700))
        #expect(!due(success: -11 * 3600, attempt: nil))
    }

    @Test func dueOnTheNextDay() {
        #expect(due(success: -13 * 3600, attempt: -13 * 3600))
    }

    @Test func failedAttemptWaitsForTheRetryInterval() {
        #expect(!due(success: nil, attempt: -60))
        #expect(!due(success: -30 * 3600, attempt: -BackgroundScanSchedule.retryInterval + 1))
        #expect(due(success: -30 * 3600, attempt: -BackgroundScanSchedule.retryInterval))
    }

    @Test func timestampsInTheFutureAreIgnored() {
        #expect(due(success: 3600, attempt: 3600))
    }
}

@Suite struct BackgroundScanStateStoreTests {
    private func temporaryStore() -> BackgroundScanStateStore {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FluffTests-\(UUID().uuidString)", isDirectory: true)
        return BackgroundScanStateStore(fileURL: dir.appendingPathComponent("background.json"))
    }

    @Test func missingFileIsEmptyState() {
        #expect(temporaryStore().load() == BackgroundScanState())
    }

    @Test func saveThenLoadRoundTrips() throws {
        let store = temporaryStore()
        let state = BackgroundScanState(
            lastQuickScan: Date(timeIntervalSince1970: 1_768_478_400),
            lastQuickScanAttempt: Date(timeIntervalSince1970: 1_768_478_300),
            notifications: NotificationMemory(
                lastState: .tight, stateNotified: .tight, stateNotifiedDay: 20_468, growthNotifiedDay: ["a": 20_467]))
        try store.save(state)
        #expect(store.load() == state)
    }

    @Test func corruptOrPartialFileFallsBack() throws {
        let store = temporaryStore()
        try FileManager.default.createDirectory(
            at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.fileURL)
        #expect(store.load() == BackgroundScanState())

        try Data(#"{ "notifications": { "lastState": "critical", "newer": 1 }, "lastQuickScan": 5 }"#.utf8)
            .write(to: store.fileURL)
        let loaded = store.load()
        #expect(loaded.notifications.lastState == .critical)
        #expect(loaded.lastQuickScan == nil)
    }
}

@Suite struct BackgroundQuickScanTests {
    /// Records the mode it was asked for and answers with a fixed tree, or with nothing.
    private final class StubScanner: Scanning, @unchecked Sendable {
        let finishes: Bool
        private let lock = NSLock()
        private var seen: [ScanMode] = []
        var modes: [ScanMode] { lock.withLock { seen } }

        init(finishes: Bool) { self.finishes = finishes }

        func scan(_ root: URL, mode: ScanMode) -> AsyncStream<ScanEvent> {
            lock.withLock { seen.append(mode) }
            return AsyncStream { continuation in
                if finishes {
                    let node = SizeNode(
                        url: root, isDirectory: true, bytes: 0, inode: 1, modified: nil, children: [])
                    continuation.yield(.finished(SizeTree(root: node, skipped: [], scannedAt: Date())))
                }
                continuation.finish()
            }
        }
    }

    private struct StubMatcher: RuleMatching {
        let result: [Finding]
        func findings(in tree: SizeTree) async throws -> [Finding] { result }
    }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [[String: Int64]] = []
        var calls: [[String: Int64]] { lock.withLock { stored } }
        func record(_ bytes: [String: Int64]) { lock.withLock { stored.append(bytes) } }
    }

    private let home = URL(fileURLWithPath: "/tmp/fluff-home")

    private func finding(_ id: String, bytes: Int64) -> Finding {
        Finding(rule: RuleFixtures.pathsRule(id: id), items: [], bytes: bytes, lastUsed: nil, preselected: false)
    }

    @Test func scansTheRootsAndRecordsBytesPerRule() async throws {
        let scanner = StubScanner(finishes: true)
        let recorder = Recorder()
        let findings = [finding("a.cache", bytes: 5), finding("b.cache", bytes: -3)]
        let scan = BackgroundQuickScan(
            scanner: scanner, matcher: StubMatcher(result: findings), record: recorder.record)
        let roots = [home.appendingPathComponent("Library/Caches/test")]

        let result = try await scan.run(home: home, roots: roots)

        #expect(result == findings)
        #expect(scanner.modes == [.quick(roots: roots)])
        #expect(recorder.calls == [["a.cache": 5, "b.cache": 0]])
    }

    @Test func unfinishedScanRecordsNothing() async throws {
        let recorder = Recorder()
        let scan = BackgroundQuickScan(
            scanner: StubScanner(finishes: false), matcher: StubMatcher(result: [finding("a.cache", bytes: 5)]),
            record: recorder.record)
        #expect(try await scan.run(home: home, roots: []) == nil)
        #expect(recorder.calls.isEmpty)
    }

    @Test func appendsToHistoryInATemporaryDirectory() async throws {
        let dir = try RuleFixtures.makeTempHome()
        let history = HistoryStore(fileURL: dir.appendingPathComponent("history.jsonl"))
        let scan = BackgroundQuickScan(
            scanner: StubScanner(finishes: true), matcher: StubMatcher(result: [finding("a.cache", bytes: 7)])
        ) { bytes in
            try history.append(HistorySample(day: "2026-01-15", free: 1, rules: bytes))
        }
        _ = try await scan.run(home: home, roots: [])
        #expect(try history.load() == [HistorySample(day: "2026-01-15", free: 1, rules: ["a.cache": 7])])
    }

    @Test func quickRootsAreTheFixedPartOfEachPattern() {
        let rules = [
            RuleFixtures.pathsRule(id: "a", paths: ["~/Library/Caches/test", "~/Library/Caches/*.ShipIt"]),
            RuleFixtures.pathsRule(id: "b", paths: ["~/Library/Caches/test", "~/*/node_modules", "not-a-home-path"]),
            RuleFixtures.pathsRule(id: "c", paths: ["~/.cache/tool/v[0-9]/blobs"]),
        ]
        let roots = BackgroundQuickScan.quickRoots(rules: rules, home: home).map(\.path)
        #expect(
            roots == [
                "/tmp/fluff-home/Library/Caches/test",
                "/tmp/fluff-home/Library/Caches",
                "/tmp/fluff-home/.cache/tool",
            ])
    }

    @Test func bundledCatalogNeverAsksForTheWholeHome() throws {
        let roots = BackgroundQuickScan.quickRoots(rules: try RuleCatalog.bundled().rules, home: home)
        #expect(!roots.isEmpty)
        #expect(!roots.contains { $0.path == home.path })
    }
}

@Suite struct MenuBarSummaryTests {
    private func report(
        state: HealthState = .tight, total: Int64 = 500 * gb, free: Int64 = 100 * gb,
        smart: SmartStatus = .verified, growers: [Grower] = []
    ) -> HealthReport {
        HealthReport(
            state: state, total: total, free: free, purgeable: 0, forecastDays: nil, smart: smart,
            localSnapshotCount: 0, topGrowers: growers)
    }

    @Test func showsStateFreeSafeAndTopGrower() {
        let growers = [
            Grower(id: "a", name: "Build cache", grownBytes: 8 * gb), Grower(id: "b", name: "B", grownBytes: gb),
        ]
        let summary = MenuBarSummary(report: report(growers: growers), safeBytes: 41 * gb)
        #expect(summary.level == .tight)
        #expect(summary.stateTitle == "Tight")
        #expect(abs(summary.usedFraction - 0.8) < 0.0001)
        #expect(summary.freeText == OverviewSummary.freeText(free: 100 * gb, total: 500 * gb))
        #expect(summary.safeText == "\(ByteFormat.string(41 * gb)) safe to clean")
        #expect(summary.topGrowerText == "Build cache grew by \(ByteFormat.string(8 * gb)) this week")
        #expect(summary.accessibilityLabel.contains("Tight"))
    }

    @Test func leavesOutWhatIsNotKnown() {
        let summary = MenuBarSummary(report: report(state: .healthy), safeBytes: nil)
        #expect(summary.level == .healthy)
        #expect(summary.safeText == nil)
        #expect(summary.topGrowerText == nil)
    }

    @Test func failingDiskOverridesTheState() {
        let summary = MenuBarSummary(report: report(state: .healthy, smart: .failing), safeBytes: 0)
        #expect(summary.level == .critical)
        #expect(summary.stateTitle == "Back up now")
    }

    @Test func fractionIsClamped() {
        #expect(MenuBarSummary(report: report(total: 0, free: 5), safeBytes: nil).usedFraction == 0)
        #expect(MenuBarSummary(report: report(total: 10, free: 50), safeBytes: nil).usedFraction == 0)
        #expect(MenuBarSummary(report: report(state: .critical, total: 10, free: -1), safeBytes: nil).usedFraction == 1)
    }
}
