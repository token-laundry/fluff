import Foundation

@testable import FluffKit

/// Records every plan it is asked to run and changes nothing.
final class CleanUpRecordingCleaner: CleanUpRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(plan: CleanPlan, dryRun: Bool)] = []
    /// Outcome per rule id. Rules that are not listed end as done.
    let outcomes: [String: ActionOutcome]
    /// Stop after this many actions, as a cancelled run does.
    let limit: Int?

    init(outcomes: [String: ActionOutcome] = [:], limit: Int? = nil) {
        self.outcomes = outcomes
        self.limit = limit
    }

    var plans: [CleanPlan] { lock.withLock { recorded.map(\.plan) } }
    var dryRuns: [Bool] { lock.withLock { recorded.map(\.dryRun) } }

    func run(
        _ plan: CleanPlan, dryRun: Bool, onResult: @escaping @Sendable (ActionResult) -> Void
    ) async -> ExecutorReport {
        lock.withLock { recorded.append((plan, dryRun)) }
        var results: [ActionResult] = []
        var trashed: Int64 = 0
        var freed: Int64 = 0
        for action in plan.actions.prefix(limit ?? plan.actions.count) {
            let result = ActionResult(action: action, outcome: outcomes[action.ruleID] ?? .done)
            if result.outcome == .done {
                if action.method == .trash { trashed += action.estimatedBytes } else { freed += action.estimatedBytes }
            }
            results.append(result)
            onResult(result)
        }
        return ExecutorReport(results: results, dryRun: dryRun, freedNow: freed, movedToTrash: trashed)
    }
}

enum CleanUpFixtures {
    static let home = URL(fileURLWithPath: "/Users/sample", isDirectory: true)

    static func rule(
        _ id: String,
        tier: Tier = .safe,
        remove: Removal = Removal(kind: .delete),
        dataLoss: String? = nil
    ) -> Rule {
        Rule(
            id: id, name: "Name of \(id)", category: .apps, tier: tier,
            detect: Detect(kind: .paths, paths: ["~/Library/Caches/\(id)"]),
            remove: remove, why: "Why.", restore: "Restore.", dataLoss: dataLoss
        )
    }

    /// A finding with one item per size in `items`, or a command finding when `items` is empty.
    static func finding(
        _ id: String,
        tier: Tier = .safe,
        bytes: Int64 = 100,
        items: Int = 1,
        remove: Removal = Removal(kind: .delete),
        dataLoss: String? = nil,
        preselected: Bool? = nil,
        variant: String? = nil
    ) -> Finding {
        let rule = rule(id, tier: tier, remove: remove, dataLoss: dataLoss)
        let made = (0..<items).map { index in
            Item(
                url: home.appendingPathComponent("Library/Caches/\(id)/\(variant ?? "item")-\(index)"),
                bytes: bytes / Int64(max(items, 1)), inode: UInt64(index + 1), modified: nil
            )
        }
        return Finding(
            rule: rule, items: made, bytes: bytes, lastUsed: nil,
            preselected: preselected ?? (tier == .safe), variant: variant
        )
    }

    static let volumes = finding(
        "volumes", tier: .review, bytes: 900, items: 0,
        remove: Removal(kind: .command, command: ["tool", "volume", "prune"]),
        dataLoss: "Everything in the volumes is gone."
    )

    /// Treats every tool as installed, so command rules plan their command.
    static let builder = ExecutorPlanBuilder(isToolInstalled: { _ in true })
}

/// Collects what the view model was asked to ignore.
final class CleanUpIgnoreRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    let failing: Bool

    init(failing: Bool = false) {
        self.failing = failing
    }

    var ruleIDs: [String] { lock.withLock { recorded } }

    func add(_ ruleID: String) throws {
        if failing { throw TestFailure() }
        lock.withLock { recorded.append(ruleID) }
    }
}

/// A list of running apps a test can change while a model holds on to it.
final class CleanUpRunningApps: @unchecked Sendable {
    var apps: [RunningApp] = []
}
