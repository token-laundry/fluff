import Foundation
import Testing

@testable import FluffKit

private let gb: Int64 = 1_000_000_000

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

private func time(_ day: String, hour: Int = 12) -> Date {
    HistoryCharts.date(of: day, calendar: utc)!.addingTimeInterval(Double(hour - 12) * 3600)
}

private func entry(
    _ method: ActionLogMethod,
    day: String = "2026-12-10",
    hour: Int = 12,
    rule: String = "test.rule",
    path: String? = "/Users/sample/Models",
    command: [String]? = nil,
    estimated: Int64 = 5 * gb,
    bytes: Int64? = nil,
    result: ActionLogResult = .done,
    reason: String? = nil,
    detail: String? = nil,
    dryRun: Bool = false,
    trashPath: String? = nil,
    inode: UInt64? = nil,
    restores: UUID? = nil
) -> ActionLogEntry {
    ActionLogEntry(
        time: time(day, hour: hour), actionID: nil, ruleID: rule, method: method, path: path, command: command,
        estimatedBytes: estimated, bytes: bytes, result: result, reason: reason, detail: detail, dryRun: dryRun,
        trashPath: trashPath, inode: inode, restores: restores
    )
}

private func rows(
    _ entries: [ActionLogEntry],
    presence: HistoryTrashPresence = .present,
    names: [String: String] = [:]
) -> [HistoryActionRow] {
    HistoryActions.rows(entries: entries, ruleName: { names[$0] }, home: "/Users/sample", presence: { _ in presence })
}

@Suite struct HistoryChartTests {
    @Test func tightThresholdIsTheLargerOfTwentyPercentAndFiftyGigabytes() {
        #expect(HistoryCharts.tightThreshold(total: 500 * gb) == 100 * gb)
        #expect(HistoryCharts.tightThreshold(total: 120 * gb) == 50 * gb)
        #expect(HistoryCharts.tightThreshold(total: 0) == nil)
    }

    @Test(arguments: [500 * gb, 120 * gb, 251 * gb + 3, 1_000 * gb + 1])
    func tightThresholdAgreesWithTheHealthModel(total: Int64) throws {
        let threshold = try #require(HistoryCharts.tightThreshold(total: total))
        #expect(HealthThresholds.state(free: threshold, total: total) == .healthy)
        #expect(HealthThresholds.state(free: threshold - 1, total: total) != .healthy)
    }

    @Test func windowKeepsTheLastDaysCountingToday() {
        let samples = [
            HistorySample(day: "2026-11-01", free: 1),
            HistorySample(day: "2026-11-11", free: 2),
            HistorySample(day: "2026-11-12", free: 3),
            HistorySample(day: "2026-12-11", free: 4),
        ]
        #expect(HistoryCharts.window(samples, range: .month, today: "2026-12-11").map(\.free) == [3, 4])
        #expect(HistoryCharts.window(samples, range: .quarter, today: "2026-12-11").count == 4)
        #expect(HistoryCharts.window(samples, range: .all, today: "2026-12-11").count == 4)
        #expect(HistoryCharts.window(samples, range: .month, today: "not a day").count == 4)
        #expect(HistoryCharts.window([], range: .month, today: "2026-12-11").isEmpty)
    }

    @Test func freePointsAreSortedAndSkipBadDays() {
        let points = HistoryCharts.freePoints(
            [
                HistorySample(day: "2026-12-03", free: 70 * gb),
                HistorySample(day: "nonsense", free: 1),
                HistorySample(day: "2026-12-01", free: -5),
            ],
            calendar: utc
        )
        #expect(points.map(\.day) == ["2026-12-01", "2026-12-03"])
        #expect(points.map(\.free) == [0, 70 * gb])
        #expect(utc.component(.hour, from: points[0].date) == 12)
        #expect(utc.component(.day, from: points[1].date) == 3)
    }

    @Test func categoryPointsFoldRulesAndFillGaps() {
        let groups: [String: OverviewCategory] = ["a.cache": .apps, "b.cache": .apps, "ai.models": .ai]
        let points = HistoryCharts.categoryPoints(
            [
                HistorySample(day: "2026-12-01", free: 1, rules: ["a.cache": 2 * gb, "b.cache": gb, "/Users/sample/x": 9 * gb]),
                HistorySample(day: "2026-12-02", free: 1),
                HistorySample(day: "2026-12-03", free: 1, rules: ["ai.models": 4 * gb, "a.cache": 0]),
                HistorySample(day: "2026-12-04", free: 1, rules: ["/Users/sample/x": gb]),
            ],
            calendar: utc
        ) { groups[$0] }

        #expect(points.map(\.day) == ["2026-12-01", "2026-12-01", "2026-12-03", "2026-12-03"])
        #expect(points.map(\.category) == [.apps, .ai, .apps, .ai])
        #expect(points.map(\.bytes) == [3 * gb, 0, 0, 4 * gb])
        #expect(HistoryCharts.dayCount(points) == 2)
        #expect(HistoryCharts.categoryPoints([], calendar: utc) { groups[$0] }.isEmpty)
    }

    @Test func changeTextSaysWhichWayFreeSpaceMoved() {
        func points(_ values: [(String, Int64)]) -> [HistoryFreePoint] {
            HistoryCharts.freePoints(values.map { HistorySample(day: $0.0, free: $0.1) }, calendar: utc)
        }
        #expect(HistoryCharts.changeText(points([("2026-12-01", 80 * gb), ("2026-12-11", 68 * gb)])) == "Down 12.0 GB in 10 days.")
        #expect(HistoryCharts.changeText(points([("2026-12-10", 60 * gb), ("2026-12-11", 61 * gb)])) == "Up 1.0 GB in 1 day.")
        #expect(HistoryCharts.changeText(points([("2026-12-01", gb), ("2026-12-03", gb)])) == "No change in 2 days.")
        #expect(HistoryCharts.changeText(points([("2026-12-01", gb)])) == nil)
        #expect(HistoryCharts.changeText([]) == nil)
    }

    @Test func freeDescriptionReadsTheChart() {
        let points = HistoryCharts.freePoints(
            [HistorySample(day: "2026-12-01", free: 80 * gb), HistorySample(day: "2026-12-11", free: 72 * gb)],
            calendar: utc
        )
        #expect(
            HistoryCharts.freeDescription(points, tightThreshold: 100 * gb)
                == "72.0 GB free on the last day. Down 8.0 GB in 10 days. Tight below 100 GB."
        )
        #expect(HistoryCharts.freeDescription([], tightThreshold: nil) == "No history yet.")
    }
}

@Suite struct HistoryActionTests {
    @Test func rowsAreNewestFirstWithoutDryRuns() {
        let trashed = entry(.trash, hour: 9, rule: "ai.models", bytes: 4 * gb, trashPath: "/Users/sample/.Trash/Models")
        let dry = entry(.delete, hour: 10, result: .planned, dryRun: true)
        let command = entry(.command, hour: 11, path: nil, command: ["tool", "prune", "--all"], bytes: nil)
        let result = rows([trashed, dry, command], names: ["ai.models": "Downloaded models"])

        #expect(result.map(\.id) == [command.id, trashed.id])
        #expect(result[0].title == "test.rule")
        #expect(result[0].target == "tool prune --all")
        #expect(result[0].kind == .command)
        #expect(result[0].bytes == 5 * gb)
        #expect(result[0].restore == .notApplicable)
        #expect(result[1].title == "Downloaded models")
        #expect(result[1].target == "~/Models")
        #expect(result[1].bytes == 4 * gb)
        #expect(result[1].canRestore)
        #expect(rows([]).isEmpty)
    }

    @Test func onlyACompletedMoveToTrashCanBeRestored() {
        let trash = "/Users/sample/.Trash/Models"
        let cases: [(ActionLogEntry, HistoryRestoreState)] = [
            (entry(.trash, trashPath: trash), .available),
            (entry(.delete), .notApplicable),
            (entry(.command, path: nil, command: ["tool"]), .notApplicable),
            (entry(.trash, result: .failed, trashPath: trash), .notApplicable),
            (entry(.trash, result: .refused, reason: "protected"), .notApplicable),
            (entry(.trash, trashPath: nil), .notApplicable),
            (entry(.trash, dryRun: true, trashPath: trash), .notApplicable),
        ]
        for (entry, expected) in cases {
            #expect(HistoryActions.restoreState(of: entry, in: [entry]) { _ in .present } == expected)
        }
    }

    @Test func restoreStateFollowsTheTrashAndTheLog() {
        let trashed = entry(.trash, hour: 9, trashPath: "/Users/sample/.Trash/Models")
        #expect(rows([trashed], presence: .present)[0].restore == .available)
        #expect(rows([trashed], presence: .unknown)[0].restore == .available)
        #expect(rows([trashed], presence: .missing)[0].restore == .goneFromTrash)

        let failed = entry(.restore, hour: 10, result: .failed, restores: trashed.id)
        #expect(rows([trashed, failed]).last?.restore == .available)

        let done = entry(.restore, hour: 11, restores: trashed.id)
        let result = rows([trashed, failed, done], presence: .missing)
        #expect(result.map(\.kind) == [.restored, .restored, .trashed])
        #expect(result[2].restore == .restored(done.time))
        #expect(!result[2].canRestore)
        #expect(result[0].restore == .notApplicable)
    }

    @Test func groupsByDayWithTotalsOfWhatStillStands() {
        let trashed = entry(.trash, day: "2026-12-10", hour: 9, bytes: 4 * gb, trashPath: "/t/a")
        let restored = entry(.restore, day: "2026-12-11", hour: 8, restores: trashed.id)
        let deleted = entry(.delete, day: "2026-12-10", hour: 10, bytes: 2 * gb)
        let failed = entry(.delete, day: "2026-12-10", hour: 11, result: .failed, detail: "busy")
        let older = entry(.command, day: "2026-11-30", path: nil, command: ["tool"], bytes: gb)
        let groups = HistoryActions.groups(
            rows([trashed, restored, deleted, failed, older]),
            now: time("2026-12-11", hour: 20), calendar: utc, locale: Locale(identifier: "en_US_POSIX")
        )

        #expect(groups.map(\.day) == ["2026-12-11", "2026-12-10", "2026-11-30"])
        #expect(groups.map(\.title) == ["Today, December 11", "Yesterday, December 10", "Monday, November 30"])
        #expect(groups[0].summary == nil)
        #expect(groups[1].rows.map(\.id) == [failed.id, deleted.id, trashed.id])
        #expect(groups[1].cleanedBytes == 2 * gb)
        #expect(groups[1].summary == "1 cleanup, 2.0 GB")
        #expect(groups[2].summary == "1 cleanup, 1.0 GB")
        #expect(HistoryActions.groups([], now: time("2026-12-11"), calendar: utc).isEmpty)
    }

    @Test func displayPathShortensOnlyTheHomeFolder() {
        #expect(HistoryActions.displayPath("/Users/sample/Library/Caches", home: "/Users/sample") == "~/Library/Caches")
        #expect(HistoryActions.displayPath("/Users/sample", home: "/Users/sample/") == "~")
        #expect(HistoryActions.displayPath("/Users/sampler/x", home: "/Users/sample") == "/Users/sampler/x")
        #expect(HistoryActions.displayPath("/private/var/x", home: "/") == "/private/var/x")
        #expect(HistoryActions.displayPath("/private/var/x", home: "") == "/private/var/x")
    }

    @Test func statusAndProblemText() {
        let all = rows([
            entry(.trash, hour: 1, trashPath: "/t/a"),
            entry(.delete, hour: 2),
            entry(.command, hour: 3, path: nil, command: ["tool"], result: .failed, detail: "exit status 1"),
            entry(.delete, hour: 4, result: .refused, reason: "protectedPath"),
            entry(.restore, hour: 5),
        ])
        #expect(
            all.reversed().map(HistoryActions.statusText) == [
                "Moved to Trash", "Deleted for good", "Cleanup command failed", "Refused by the safety check", "Put back",
            ]
        )
        #expect(all.reversed().map(HistoryActions.problemText) == [nil, nil, "exit status 1", "protectedPath", nil])
    }

    @Test func restoreNotesAndAccessibilityLabel() {
        let trashed = entry(.trash, hour: 9, bytes: 4 * gb, trashPath: "/t/a")
        let gone = rows([trashed], presence: .missing, names: ["test.rule": "Models"])[0]
        #expect(HistoryActions.restoreNote(gone) == "No longer in the Trash")
        #expect(
            HistoryActions.accessibilityLabel(gone) == "Models, Moved to Trash, ~/Models, 4.0 GB, No longer in the Trash"
        )
        let back = rows([trashed, entry(.restore, hour: 10, restores: trashed.id)])[1]
        #expect(HistoryActions.restoreNote(back) == "Put back since")
        #expect(HistoryActions.restoreNote(rows([trashed])[0]) == nil)
        #expect(HistoryActions.restoreQuestion(gone).contains("~/Models"))

        let failed = rows([entry(.delete, hour: 11, bytes: 2 * gb, result: .failed, detail: "busy")])[0]
        #expect(HistoryActions.accessibilityLabel(failed).contains("2.0 GB not removed"))
    }

    @Test func dayTitlesAddTheYearOnlyForAnotherYear() {
        let groups = HistoryActions.groups(
            rows([entry(.delete, day: "2025-12-31", hour: 9), entry(.delete, day: "2026-01-01", hour: 9)]),
            now: time("2026-01-01", hour: 20), calendar: utc, locale: Locale(identifier: "en_US_POSIX")
        )
        #expect(groups.map(\.title) == ["Today, January 1", "Yesterday, December 31, 2025"])
    }

    @Test func everyRestoreFailureHasItsOwnPlainReason() {
        let errors: [TrashRestoreError] = [
            .notRestorable, .trashedItemMissing, .trashedItemChanged, .destinationExists,
            .moveFailed("rename failed, errno 13"), .logUnavailable,
        ]
        let texts = errors.map { HistoryActions.restoreFailureText($0, target: "~/Models") }
        #expect(Set(texts).count == errors.count)
        #expect(texts[1].contains("not found in the Trash"))
        #expect(texts[3].contains("already exists at ~/Models"))
        #expect(texts[4].contains("errno 13"))
        for text in texts { #expect(text.hasSuffix(".")) }
    }

    @Test func trashPresenceReadsOnlyATemporaryDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fluff-history-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let item = directory.appendingPathComponent("Models")
        try Data("x".utf8).write(to: item)
        var info = stat()
        #expect(lstat(item.path, &info) == 0)
        let inode = UInt64(info.st_ino)

        #expect(HistoryActions.trashPresence(of: entry(.trash, trashPath: item.path, inode: inode)) == .present)
        #expect(HistoryActions.trashPresence(of: entry(.trash, trashPath: item.path)) == .present)
        #expect(HistoryActions.trashPresence(of: entry(.trash, trashPath: item.path, inode: inode + 1)) == .missing)
        #expect(HistoryActions.trashPresence(of: entry(.trash, trashPath: item.path + "-gone")) == .missing)
        #expect(HistoryActions.trashPresence(of: entry(.trash, trashPath: nil)) == .missing)
    }
}
