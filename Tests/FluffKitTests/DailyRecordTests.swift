import Foundation
import Testing

@testable import FluffKit

/// The daily sample taken by `fluff record`.
@Suite struct DailyRecordTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    private func store() -> BackgroundScanStateStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fluff-record-\(UUID().uuidString)")
        return BackgroundScanStateStore(fileURL: directory.appendingPathComponent("background.json"))
    }

    private func cleanUp(_ store: BackgroundScanStateStore) {
        try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent())
    }

    private let noon = Date(timeIntervalSince1970: 1_800_000_000)
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test func aDayIsRecordedOnceAndTheNextDayAgain() async {
        let store = store()
        defer { cleanUp(store) }
        let free = Counter()
        let scans = Counter()
        func record(at date: Date) async -> DailyRecord.Outcome {
            await DailyRecord(
                stateStore: store,
                recordFreeSpace: { free.add() },
                quickScan: {
                    scans.add()
                    return [CleanUpFixtures.finding("cache"), CleanUpFixtures.finding("logs")]
                },
                now: { date }, calendar: utc
            ).run()
        }

        #expect(await record(at: noon) == .recorded(rules: 2))
        #expect(store.load().lastQuickScan == noon)
        #expect(await record(at: noon.addingTimeInterval(3_600)) == .notDue)
        #expect(scans.count == 1)
        #expect(free.count == 1, "a run that is not due writes nothing")
        #expect(await record(at: noon.addingTimeInterval(86_400)) == .recorded(rules: 2))
        #expect(scans.count == 2)
    }

    @Test func anUnfinishedScanWaitsAnHourAndKeepsOtherState() async {
        let store = store()
        defer { cleanUp(store) }
        var state = BackgroundScanState()
        state.latestVersion = "9.9.9"
        try? store.save(state)
        func record(at date: Date, finishes: Bool) async -> DailyRecord.Outcome {
            await DailyRecord(
                stateStore: store, recordFreeSpace: {},
                quickScan: { finishes ? [] : nil }, now: { date }, calendar: utc
            ).run()
        }

        #expect(await record(at: noon, finishes: false) == .incomplete)
        #expect(store.load().lastQuickScan == nil)
        #expect(await record(at: noon.addingTimeInterval(600), finishes: true) == .notDue)
        #expect(await record(at: noon.addingTimeInterval(3_700), finishes: true) == .recorded(rules: 0))
        #expect(store.load().latestVersion == "9.9.9", "what the app remembers stays")
    }

    @Test func aScanThatThrowsIsIncomplete() async {
        let store = store()
        defer { cleanUp(store) }
        struct Failure: Error {}
        let outcome = await DailyRecord(
            stateStore: store, recordFreeSpace: { throw Failure() }, quickScan: { throw Failure() },
            now: { noon }, calendar: utc
        ).run()
        #expect(outcome == .incomplete)
    }

    @Test func theCommandTakesNoOptionsAndReportsTheOutcome() async throws {
        #expect(try CLIParser.parse(["record"]) == .record)
        #expect(throws: CLIUsageError.self) { try CLIParser.parse(["record", "--full"]) }
        #expect(try CLIParser.parse(["record", "--help"]) == .help)
    }
}
