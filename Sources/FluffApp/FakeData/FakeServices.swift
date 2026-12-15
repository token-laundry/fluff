import Foundation
import FluffKit

// Fake implementations of the FluffKit protocols for fake data mode and SwiftUI previews.
// They return fixed sample data and never read or change anything on disk.

/// Emits a few progress events, then the sample tree.
struct FakeScanner: Scanning {
    /// Pause between events, so the UI shows a running scan for a moment.
    var stepDelay: Duration = .milliseconds(150)

    func scan(_ root: URL, mode: ScanMode) -> AsyncStream<ScanEvent> {
        let delay = stepDelay
        return AsyncStream { continuation in
            let task = Task {
                let tree = SampleData.tree
                let steps = 5
                for step in 1...steps {
                    try? await Task.sleep(for: delay)
                    if Task.isCancelled { break }
                    let progress = ScanProgress(
                        entriesSeen: step * 40_000,
                        bytesSeen: tree.root.bytes / Int64(steps) * Int64(step),
                        currentPath: tree.root.children[(step - 1) % tree.root.children.count].url.path
                    )
                    continuation.yield(.progress(progress))
                }
                if !Task.isCancelled {
                    for path in tree.skipped {
                        continuation.yield(.skipped(path))
                    }
                    continuation.yield(.finished(tree))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Returns the sample findings for any tree.
struct FakeRuleMatcher: RuleMatching {
    func findings(in tree: SizeTree) async throws -> [Finding] {
        SampleData.findings
    }
}

/// Reports actions as done without doing anything. A dry run and a real run look the same.
/// Nothing is read, removed, moved or run, and nothing is written to the action log.
/// To show a failure in the results, the app cache sample is always refused as in use.
struct FakeCleaner: Cleaning, CleanUpRunning {
    /// Pause per action, so the progress view is visible for a moment.
    var stepDelay: Duration = .milliseconds(250)
    static let refusedRuleID = "sample.app-cache"

    func execute(_ plan: CleanPlan, dryRun: Bool) -> AsyncStream<ActionResult> {
        AsyncStream { continuation in
            let task = Task {
                _ = await run(plan, dryRun: dryRun) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func run(
        _ plan: CleanPlan,
        dryRun: Bool,
        onResult: @escaping @Sendable (ActionResult) -> Void
    ) async -> ExecutorReport {
        var results: [ActionResult] = []
        var freed: Int64 = 0
        var trashed: Int64 = 0
        for action in plan.actions {
            try? await Task.sleep(for: stepDelay)
            if Task.isCancelled { break }
            let refused = action.ruleID == Self.refusedRuleID
            let result = ActionResult(action: action, outcome: refused ? .refused(.owningAppRunning) : .done)
            if !refused, !dryRun {
                // Sample figures: the fake has no volume to measure.
                if action.method == .trash { trashed += action.estimatedBytes } else { freed += action.estimatedBytes }
            }
            results.append(result)
            onResult(result)
        }
        return ExecutorReport(results: results, dryRun: dryRun, freedNow: freed, movedToTrash: trashed)
    }
}

/// The Files screen on sample data: fixed answers, a short pretend search, and no disk.
enum FakeFiles {
    static var services: FilesServices {
        FilesServices(
            refusal: { item in
                if ManualTrash.protectedReason(for: item.url, home: SampleData.homeURL) != nil { return .denylisted }
                return item.url.path.contains(SampleData.trackedFolder) ? .containsGitTrackedFiles : nil
            },
            findDuplicates: { _, progress in
                let result = SampleData.duplicates
                let copies = result.groups.flatMap(\.copies)
                let total = copies.reduce(0) { $0 + $1.logicalBytes }
                let steps = 6
                for step in 0...steps {
                    try await Task.sleep(for: .milliseconds(150))
                    progress(
                        DuplicateProgress(
                            filesHashed: copies.count * step / steps, bytesHashed: total / Int64(steps) * Int64(step),
                            totalFiles: copies.count, totalBytes: total))
                }
                return result
            },
            isUnchanged: { _ in true }
        )
    }
}

/// Returns the sample health report.
struct FakeHealthReporter: HealthReporting {
    func report() async throws -> HealthReport {
        SampleData.healthReport
    }
}
