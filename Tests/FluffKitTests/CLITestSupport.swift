import Foundation
import Testing

@testable import FluffKit

/// Collects what a command printed.
final class CLICapture: @unchecked Sendable {
    private let lock = NSLock()
    private var outLines: [String] = []
    private var errLines: [String] = []

    var out: String { lock.withLock { outLines.joined(separator: "\n") } }
    var err: String { lock.withLock { errLines.joined(separator: "\n") } }

    var output: CLIOutput {
        CLIOutput(
            out: { line in self.lock.withLock { self.outLines.append(line) } },
            err: { line in self.lock.withLock { self.errLines.append(line) } }
        )
    }

    /// Standard output parsed as one JSON object.
    func json() throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(out.utf8))
        return try #require(object as? [String: Any])
    }
}

/// Counts calls, for proving that something was or was not reached.
final class CLICounter: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Bool] = []

    /// The `dryRun` flag of every call, in order.
    var calls: [Bool] { lock.withLock { recorded } }
    func record(_ dryRun: Bool) { lock.withLock { recorded.append(dryRun) } }
}

enum CLIRules {
    static let safe = ExecutorRules.delete
    static let review = Rule(
        id: "test.models", name: "Test models", category: .ai, tier: .review,
        detect: Detect(kind: .paths, paths: ["~/Models"]), remove: Removal(kind: .trash),
        why: "Test.", restore: "Test.")
    static let volumes = Rule(
        id: "test.volumes", name: "Test volumes", category: .containers, tier: .review,
        detect: Detect(kind: .command, command: ["tool", "df"]),
        remove: Removal(kind: .command, command: ["tool", "volume", "prune"]),
        why: "Test.", restore: "Test.", dataLoss: "Everything in the volumes is gone for good.")
    static let all = [safe, review, volumes]
}

/// A CLI wired to fakes: fixed findings, and the real executor over a fake home in a
/// temporary directory. Nothing outside that directory can be reached.
final class CLIFixture {
    let files: ExecutorFixture
    let runner: FakeRunner
    let executions = CLICounter()
    let scans = CLICounter()
    var findings: [Finding] = []
    var unavailable: [UnavailableRule] = []
    /// The tree a full scan returns, for the commands that list files.
    var tree: SizeTree?
    var now = Date()
    var health: Result<HealthReport, TestFailure> = .success(CLIFixture.report())

    init(runner: FakeRunner = FakeRunner()) throws {
        files = try ExecutorFixture()
        self.runner = runner
    }

    var homeURL: URL { URL(fileURLWithPath: files.home.home) }

    static func report(forecastDays: Int? = nil, smart: SmartStatus = .verified) -> HealthReport {
        HealthReport(
            state: .tight, total: 500_000_000_000, free: 60_000_000_000, purgeable: 2_000_000_000,
            forecastDays: forecastDays, smart: smart, localSnapshotCount: 2,
            topGrowers: [Grower(id: "test.paths", name: "Test cache", grownBytes: 3_100_000_000)])
    }

    /// A finding for `rule` over files created below the fake home.
    func finding(_ rule: Rule, paths: [String] = [], bytes: Int64 = 1_500_000, preselected: Bool? = nil) throws -> Finding {
        let items = try paths.map { relative -> Item in
            let path = try files.home.file(files.home.h(relative))
            return Item(url: URL(fileURLWithPath: path), bytes: bytes, inode: files.home.inode(path), modified: nil)
        }
        return Finding(
            rule: rule, items: items, bytes: max(bytes, bytes * Int64(items.count)), lastUsed: nil,
            preselected: preselected ?? (rule.tier == .safe))
    }

    func environment() -> CLIEnvironment {
        let executor = files.executor(
            inputs: { ExecutorInputs(rules: CLIRules.all, ignoreList: .empty) }, runner: runner)
        let findings = findings
        let unavailable = unavailable
        let health = health
        let executions = executions
        let scans = scans
        let tree = tree
        let now = now
        let home = homeURL
        let safetyGuard = files.home.makeGuard()
        return CLIEnvironment(
            home: homeURL,
            health: { try health.get() },
            catalog: { try RuleCatalog(rules: CLIRules.all) },
            scan: { full in
                scans.record(full)
                return CLIScanResult(findings: findings, unavailable: unavailable, tree: tree)
            },
            plan: { ExecutorPlanBuilder(isToolInstalled: { _ in true }).plan(for: $0) },
            execute: { plan, dryRun in
                executions.record(dryRun)
                return await executor.run(plan, dryRun: dryRun)
            },
            manualRefusal: { ManualTrash.refusal(for: $0, home: home, safetyGuard: safetyGuard) },
            now: { now }
        )
    }

    /// Runs `fluff` with `arguments` and returns the exit code and what it printed.
    func run(_ arguments: String...) async -> (code: Int32, capture: CLICapture) {
        let capture = CLICapture()
        let code = await CLI.run(arguments: arguments, environment: environment(), output: capture.output)
        return (code, capture)
    }
}
