import Foundation
import Testing

@testable import FluffKit

private let GB = HealthThresholds.gigabyte

/// Replays recorded output keyed by command line. Anything else exits with status 1.
private func healthRunner(_ responses: [String: CommandOutput]) -> FakeRunner {
    FakeRunner(
        Dictionary(uniqueKeysWithValues: responses.map { key, output in
            (key.split(separator: " ").map(String.init), FakeRunner.Answer.output(output))
        }),
        otherwise: .output(CommandOutput(exitCode: 1, stdout: ""))
    )
}

private struct FixedCapacity: VolumeCapacityReading {
    let value: VolumeCapacity
    func capacity(of volume: URL) throws -> VolumeCapacity { value }
}

private func ok(_ text: String) -> CommandOutput {
    CommandOutput(exitCode: 0, stdout: text)
}

private func tempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("fluff-health-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Samples on consecutive days starting 2026-12-01 with the given free bytes.
private func samples(free: [Int64], rules: [[String: Int64]]? = nil) -> [HistorySample] {
    free.enumerated().map { index, value in
        let day = HistoryDay.number(of: "2026-12-01")! + index
        let date = Date(timeIntervalSince1970: Double(day) * 86_400)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return HistorySample(
            day: HistoryDay.string(for: date, calendar: utc),
            free: value,
            rules: rules?[index] ?? [:]
        )
    }
}

@Suite struct HealthThresholdTests {
    @Test(arguments: [
        // total, free, expected
        (1000 * GB, 500 * GB, HealthState.healthy),
        (1000 * GB, 200 * GB, .healthy),  // exactly 20% and >= 50 GB
        (1000 * GB, 199 * GB, .tight),  // under 20%
        (1000 * GB, 100 * GB, .tight),  // exactly 10%
        (1000 * GB, 99 * GB, .critical),  // under 10%
        (200 * GB, 60 * GB, .healthy),  // 30% and over 50 GB
        (200 * GB, 50 * GB, .healthy),  // exactly 50 GB, 25%
        (200 * GB, 49 * GB, .tight),  // under 50 GB, still over 20%
        (200 * GB, 20 * GB, .tight),  // exactly 20 GB and 10%
        (4000 * GB, 300 * GB, .critical),  // over 50 GB but under 10%
        (100 * GB, 19 * GB, .critical),  // under 20 GB
        (1000 * GB, 0, .critical),
        (0, 0, .critical),
    ])
    func state(total: Int64, free: Int64, expected: HealthState) {
        #expect(HealthThresholds.state(free: free, total: total) == expected)
    }

    @Test func purgeableIsDifferenceAndNeverNegative() {
        #expect(VolumeCapacity(total: 10, available: 3, availableForImportantUsage: 7).purgeable == 4)
        #expect(VolumeCapacity(total: 10, available: 7, availableForImportantUsage: 3).purgeable == 0)
    }
}

@Suite struct ForecastTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let label: String
        let start: Int64
        let perDay: Int64
        let count: Int
        var current: Int64? = nil
        let expected: Int?
        var testDescription: String { label }
        var free: [Int64] { (0..<count).map { start + Int64($0) * perDay } }
    }

    @Test(arguments: [
        Case(label: "six samples is too few", start: 100 * GB, perDay: -GB, count: 6, expected: nil),
        Case(label: "1 GB per day, 94 GB left", start: 100 * GB, perDay: -GB, count: 7, expected: 94),
        Case(label: "2 GB per day, 74 GB left", start: 100 * GB, perDay: -2 * GB, count: 14, expected: 37),
        Case(label: "current free overrides", start: 100 * GB, perDay: -2 * GB, count: 14, current: 10 * GB, expected: 5),
        Case(label: "flat", start: 80 * GB, perDay: 0, count: 14, expected: nil),
        Case(label: "rising", start: 50 * GB, perDay: GB, count: 14, expected: nil),
        Case(label: "decline below flat threshold", start: 80 * GB, perDay: -1000, count: 14, expected: nil),
    ])
    func daysUntilFull(_ c: Case) {
        #expect(Forecast.daysUntilFull(samples(free: c.free), currentFree: c.current) == c.expected)
    }

    @Test func usesOnlyTheLastFourteenSamples() {
        // Ten old days rising, then fourteen days falling 1 GB per day.
        let rising = (0..<10).map { 10 * GB + Int64($0) * 5 * GB }
        let falling = (0..<14).map { 200 * GB - Int64($0) * GB }
        #expect(Forecast.daysUntilFull(samples(free: rising + falling)) == 187)
    }

    @Test func toleratesGapsAndUnsortedInput() {
        let days = ["2026-12-01", "2026-12-03", "2026-12-04", "2026-12-07", "2026-12-08", "2026-12-10", "2026-12-11"]
        let base = HistoryDay.number(of: "2026-12-01")!
        let input = days.reversed().map { day in
            HistorySample(day: day, free: 100 * GB - Int64(HistoryDay.number(of: day)! - base) * GB)
        }
        #expect(Forecast.daysUntilFull(input) == 90)
    }
}

@Suite struct TopGrowerTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let label: String
        let rules: [[String: Int64]]
        let expected: [String: Int64]
        var testDescription: String { label }
    }

    @Test(arguments: [
        Case(label: "no history", rules: [], expected: [:]),
        Case(label: "single sample", rules: [["a": 10]], expected: [:]),
        Case(label: "growth and shrink", rules: [["a": 10, "b": 50], ["a": 40, "b": 20]], expected: ["a": 30]),
        Case(label: "new id counts from zero", rules: [["a": 10], ["a": 10, "new": 7]], expected: ["new": 7]),
        Case(
            label: "baseline is seven days back",
            rules: (0..<10).map { ["a": Int64($0) * 100] },
            expected: ["a": 700]
        ),
    ])
    func growth(_ c: Case) {
        let growers = TopGrowers.compute(samples(free: c.rules.map { _ in 0 }, rules: c.rules))
        #expect(Dictionary(uniqueKeysWithValues: growers.map { ($0.id, $0.grownBytes) }) == c.expected)
    }

    @Test func sortedLargestFirstLimitedAndNamed() {
        let first: [String: Int64] = ["a": 0, "b": 0, "c": 0, "d": 0]
        let last: [String: Int64] = ["a": 5, "b": 50, "c": 20, "d": 20]
        let growers = TopGrowers.compute(
            samples(free: [0, 0], rules: [first, last]), limit: 3, name: { $0.uppercased() }
        )
        #expect(growers.map(\.id) == ["b", "c", "d"])
        #expect(growers.map(\.name) == ["B", "C", "D"])
    }

    @Test func skipsDaysWithoutRuleBytes() {
        let input = samples(free: [0, 0, 0], rules: [["a": 1], ["a": 5], [:]])
        #expect(TopGrowers.compute(input).map(\.grownBytes) == [4])
    }
}

@Suite struct CommandParsingTests {
    @Test func smartVerifiedFromRecordedBootVolume() throws {
        let info = try DiskInfo.parse(Data(HealthFixtures.diskutilInfoBootVolume.utf8))
        #expect(info.smart == .verified)
        #expect(info.isInternal == true)
        #expect(info.physicalStores == ["disk0s2"])
    }

    @Test func smartFailing() throws {
        #expect(try DiskInfo.parse(Data(HealthFixtures.diskutilInfoFailing.utf8)).smart == .failing)
    }

    @Test func smartNotSupported() throws {
        let info = try DiskInfo.parse(Data(HealthFixtures.diskutilInfoExternalNotSupported.utf8))
        #expect(info.smart == .unsupported)
        #expect(info.isInternal == false)
    }

    @Test(arguments: [
        ("Verified", SmartStatus.verified),
        ("Failing", .failing),
        ("About to Fail", .failing),
        ("Not Supported", .unsupported),
        ("", .unsupported),
    ])
    func smartText(text: String, expected: SmartStatus) {
        #expect(DiskInfo.smartStatus(from: text) == expected)
    }

    @Test func garbageIsNotAPropertyList() {
        #expect(throws: DiskInfo.ParseError.self) { try DiskInfo.parse(Data("not a plist".utf8)) }
    }

    @Test func readerRunsDiskutilWithArgumentArray() async {
        let runner = healthRunner([
            "/usr/sbin/diskutil info -plist /": ok(HealthFixtures.diskutilInfoBootVolume)
        ])
        #expect(await SmartStatusReader(runner: runner).status(for: "/") == .verified)
    }

    @Test func readerFallsBackToPhysicalStore() async {
        let runner = healthRunner([
            "/usr/sbin/diskutil info -plist /": ok(HealthFixtures.diskutilInfoVolumeWithoutSmart),
            "/usr/sbin/diskutil info -plist disk0s2": ok(HealthFixtures.diskutilInfoFailing),
        ])
        #expect(await SmartStatusReader(runner: runner).status(for: "/") == .failing)
    }

    @Test func readerReportsUnsupportedWhenDiskutilFails() async {
        #expect(await SmartStatusReader(runner: healthRunner([:])).status(for: "/") == .unsupported)
    }

    @Test(arguments: [
        (HealthFixtures.tmutilNoSnapshots, 0),
        (HealthFixtures.tmutilThreeSnapshots, 3),
        (HealthFixtures.tmutilLegacyNoHeader, 2),
    ])
    func snapshotCount(text: String, count: Int) {
        #expect(LocalSnapshots.parse(text).count == count)
    }

    @Test func snapshotNames() async {
        let runner = healthRunner([
            "/usr/bin/tmutil listlocalsnapshots /": ok(HealthFixtures.tmutilThreeSnapshots)
        ])
        let names = await LocalSnapshots.list(volume: "/", runner: runner)
        #expect(names.first == "com.apple.TimeMachine.2026-12-08-101500.local")
        #expect(names.count == 3)
    }

    @Test func processRunnerUsesArgumentArray() async throws {
        let output = try await ProcessCommandRunner().runInBackground(
            Command(.path("/bin/echo"), arguments: ["a b", "$HOME"])
        )
        #expect(output.exitCode == 0)
        #expect(output.stdout == "a b $HOME\n")
    }
}

@Suite struct HistoryTests {
    @Test func missingFileIsEmpty() throws {
        let dir = try tempDirectory()
        #expect(try HistoryStore(fileURL: dir.appendingPathComponent("history.jsonl")).load().isEmpty)
    }

    @Test func appendAndLoadRoundTrip() throws {
        let store = HistoryStore(fileURL: try tempDirectory().appendingPathComponent("sub/history.jsonl"))
        try store.append(HistorySample(day: "2026-12-01", free: 10, rules: ["a": 1]))
        try store.append(HistorySample(day: "2026-12-02", free: 9))
        #expect(
            try store.load() == [
                HistorySample(day: "2026-12-01", free: 10, rules: ["a": 1]),
                HistorySample(day: "2026-12-02", free: 9),
            ])
    }

    @Test func sameDayLinesMergeLastFreeWins() throws {
        let store = HistoryStore(fileURL: try tempDirectory().appendingPathComponent("history.jsonl"))
        try store.append(HistorySample(day: "2026-12-01", free: 10))
        try store.append(HistorySample(day: "2026-12-01", free: 8, rules: ["a": 1, "b": 2]))
        try store.append(HistorySample(day: "2026-12-01", free: 7, rules: ["b": 3]))
        #expect(try store.load() == [HistorySample(day: "2026-12-01", free: 7, rules: ["a": 1, "b": 3])])
    }

    @Test func survivesTruncatedLastLineAndKeepsAppending() throws {
        let url = try tempDirectory().appendingPathComponent("history.jsonl")
        let text = """
            {"day":"2026-12-01","free":10,"rules":{}}
            {"day":"2026-12-02","free":9,"rules":{"a":1}}
            {"day":"2026-12-03","free":8,"ru
            """
        try Data(text.utf8).write(to: url)
        let store = HistoryStore(fileURL: url)
        #expect(try store.load().map(\.day) == ["2026-12-01", "2026-12-02"])

        try store.append(HistorySample(day: "2026-12-04", free: 7))
        #expect(try store.load().map(\.day) == ["2026-12-01", "2026-12-02", "2026-12-04"])
    }

    @Test func skipsCorruptLinesAnywhere() {
        let text = """
            garbage
            {"day":"2026-12-01","free":10,"rules":{}}
            {"day":"not-a-day","free":1,"rules":{}}
            {"day":"2026-02-30","free":1,"rules":{}}

            {"free":3}
            {"day":"2026-12-02","free":9,"rules":{}}
            """
        #expect(HistoryStore.decode(Data(text.utf8)).map(\.day) == ["2026-12-01", "2026-12-02"])
    }
}

@Suite struct HealthReporterTests {
    private func reporter(history: HistoryStore, day: String, available: Int64) -> HealthReporter {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: Double(HistoryDay.number(of: day)!) * 86_400 + 3600)
        return HealthReporter(
            capacityReader: FixedCapacity(
                value: VolumeCapacity(total: 500 * GB, available: available, availableForImportantUsage: available + 5 * GB)
            ),
            runner: healthRunner([
                "/usr/sbin/diskutil info -plist /": ok(HealthFixtures.diskutilInfoBootVolume),
                "/usr/bin/tmutil listlocalsnapshots /": ok(HealthFixtures.tmutilThreeSnapshots),
            ]),
            history: history,
            now: { date },
            calendar: utc
        )
    }

    @Test func reportCombinesEverythingAndRecordsHistory() async throws {
        let store = HistoryStore(fileURL: try tempDirectory().appendingPathComponent("history.jsonl"))
        for (index, day) in (1...7).map({ String(format: "2026-12-%02d", $0) }).enumerated() {
            try store.append(HistorySample(day: day, free: 100 * GB - Int64(index) * GB, rules: ["a": Int64(index) * GB]))
        }

        let report = try await reporter(history: store, day: "2026-12-08", available: 93 * GB).report()
        #expect(report.state == .tight)
        #expect(report.total == 500 * GB)
        #expect(report.free == 93 * GB)
        #expect(report.purgeable == 5 * GB)
        #expect(report.smart == .verified)
        #expect(report.localSnapshotCount == 3)
        #expect(report.forecastDays == 93)
        #expect(report.topGrowers == [Grower(id: "a", name: "a", grownBytes: 6 * GB)])
        #expect(try store.load().last == HistorySample(day: "2026-12-08", free: 93 * GB))

        // A second report the same day does not add another line.
        _ = try await reporter(history: store, day: "2026-12-08", available: 90 * GB).report()
        #expect(try store.load().count == 8)
        #expect(try store.load().last?.free == 93 * GB)
    }

    @Test func recordScanAddsRuleBytesToToday() async throws {
        let store = HistoryStore(fileURL: try tempDirectory().appendingPathComponent("history.jsonl"))
        let r = reporter(history: store, day: "2026-12-08", available: 300 * GB)
        let report = try await r.report()
        #expect(report.state == .healthy)
        #expect(report.forecastDays == nil)
        try r.recordScan(ruleBytes: ["go.build-cache": 42])
        #expect(try store.load() == [HistorySample(day: "2026-12-08", free: 300 * GB, rules: ["go.build-cache": 42])])
    }
}
