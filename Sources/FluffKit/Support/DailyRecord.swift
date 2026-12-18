import Foundation

/// The daily sample of the history, taken outside the app: the free space and the bytes per
/// rule from a quick scan of the rule locations. `fluff record` runs it, by hand or from the
/// launch agent of the app. It shares `background.json` with the app, so the two never
/// record the same day twice. It only reads from disk, apart from the history and that file.
public struct DailyRecord: Sendable {
    public enum Outcome: Sendable, Equatable {
        /// The day was recorded, with this many rules that found something.
        case recorded(rules: Int)
        /// Today is already recorded, or an attempt failed less than an hour ago.
        case notDue
        /// The scan did not finish. Only the free space was noted.
        case incomplete
    }

    let stateStore: BackgroundScanStateStore
    /// Appends the free space sample to the history, as a health report does.
    let recordFreeSpace: @Sendable () async throws -> Void
    /// Runs the quick scan and appends the bytes per rule. Nil when it did not finish.
    let quickScan: @Sendable () async throws -> [Finding]?
    let now: @Sendable () -> Date
    let calendar: Calendar

    public init(
        stateStore: BackgroundScanStateStore,
        recordFreeSpace: @escaping @Sendable () async throws -> Void,
        quickScan: @escaping @Sendable () async throws -> [Finding]?,
        now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current
    ) {
        self.stateStore = stateStore
        self.recordFreeSpace = recordFreeSpace
        self.quickScan = quickScan
        self.now = now
        self.calendar = calendar
    }

    public func run() async -> Outcome {
        var state = stateStore.load()
        guard
            BackgroundScanSchedule.isQuickScanDue(
                lastSuccess: state.lastQuickScan, lastAttempt: state.lastQuickScanAttempt, now: now(), calendar: calendar)
        else { return .notDue }

        // Written before the scan, so a run that is killed half way waits before the next try.
        state.lastQuickScanAttempt = now()
        try? stateStore.save(state)
        try? await recordFreeSpace()
        guard let findings = try? await quickScan() else { return .incomplete }

        // Read again: the app may have written to the file while the scan ran.
        state = stateStore.load()
        state.lastQuickScan = now()
        state.lastQuickScanAttempt = state.lastQuickScan
        try? stateStore.save(state)
        return .recorded(rules: BackgroundQuickScan.ruleBytes(findings).count)
    }
}
