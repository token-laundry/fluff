import Foundation

/// Where the CLI writes. Injected, so tests read what a command printed.
public struct CLIOutput: Sendable {
    /// Writes one line to standard output.
    public var out: @Sendable (String) -> Void
    /// Writes one line to standard error.
    public var err: @Sendable (String) -> Void

    public init(out: @escaping @Sendable (String) -> Void, err: @escaping @Sendable (String) -> Void) {
        self.out = out
        self.err = err
    }

    /// The process's standard output and standard error.
    public static let standard = CLIOutput(
        out: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) },
        err: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    )
}

/// How a `fluff` run ended.
public enum CLIExitCode {
    public static let ok: Int32 = 0
    /// Bad usage, a failed load or scan, a failed action, or a plan the CLI would not start.
    public static let error: Int32 = 1
    /// The guard refused at least one action and no action failed.
    public static let refused: Int32 = 2
}

/// A failure with a message for the user.
public struct CLIError: Error, Sendable, Equatable, CustomStringConvertible {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// What a scan and one pass of the rules produced.
public struct CLIScanResult: Sendable, Equatable {
    public let findings: [Finding]
    public let unavailable: [UnavailableRule]
    public let skipped: [SkippedPath]
    /// The tree the findings were read from. `large-files` and `duplicates` list from it.
    public let tree: SizeTree?

    public init(findings: [Finding], unavailable: [UnavailableRule] = [], skipped: [SkippedPath] = [], tree: SizeTree? = nil) {
        self.findings = findings
        self.unavailable = unavailable
        self.skipped = skipped
        self.tree = tree
    }
}

/// Everything the commands reach the machine through. Tests replace each part with a fake.
public struct CLIEnvironment: Sendable {
    /// The home directory. Paths below it are printed with `~`.
    public var home: URL
    public var health: @Sendable () async throws -> HealthReport
    public var catalog: @Sendable () throws -> RuleCatalog
    /// Scans and applies the rules. `full` reads the whole home folder. Only reads.
    public var scan: @Sendable (_ full: Bool) async throws -> CLIScanResult
    /// Turns selected findings into a plan. Changes nothing.
    public var plan: @Sendable ([Finding]) -> ExecutorPlanBuilder.Output
    /// Hands a plan to the delete engine. The only member that can change anything.
    public var execute: @Sendable (CleanPlan, _ dryRun: Bool) async -> ExecutorReport
    /// Why the guard would refuse to move a file to the Trash, or nil. Only reads. The lists
    /// of `large-files` and `duplicates` mark a refused file as view only.
    public var manualRefusal: @Sendable (Item) -> RefusalReason?
    /// Reads file contents for `duplicates`. Only reads.
    public var duplicateReader: any DuplicateFileReading
    /// The moment file ages are counted from.
    public var now: @Sendable () -> Date
    /// Takes today's sample for the history when it is due. See `DailyRecord`.
    public var record: @Sendable () async -> DailyRecord.Outcome

    public init(
        home: URL,
        health: @escaping @Sendable () async throws -> HealthReport,
        catalog: @escaping @Sendable () throws -> RuleCatalog,
        scan: @escaping @Sendable (_ full: Bool) async throws -> CLIScanResult,
        plan: @escaping @Sendable ([Finding]) -> ExecutorPlanBuilder.Output,
        execute: @escaping @Sendable (CleanPlan, _ dryRun: Bool) async -> ExecutorReport,
        manualRefusal: @escaping @Sendable (Item) -> RefusalReason? = { _ in nil },
        duplicateReader: any DuplicateFileReading = PosixDuplicateFileReader(),
        now: @escaping @Sendable () -> Date = { Date() },
        record: @escaping @Sendable () async -> DailyRecord.Outcome = { .notDue }
    ) {
        self.record = record
        self.manualRefusal = manualRefusal
        self.duplicateReader = duplicateReader
        self.now = now
        self.home = home
        self.health = health
        self.catalog = catalog
        self.scan = scan
        self.plan = plan
        self.execute = execute
    }

    /// The real machine.
    public static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> CLIEnvironment {
        CLIEnvironment(
            home: home,
            health: {
                let names = Dictionary(
                    uniqueKeysWithValues: ((try? RuleCatalog.bundled().rules) ?? []).map { ($0.id, $0.name) })
                let history = HistoryStore(fileURL: try HistoryStore.defaultFileURL())
                return try await HealthReporter(history: history, growerName: { names[$0] ?? $0 }).report()
            },
            catalog: { try RuleCatalog.bundled() },
            scan: { full in try await liveScan(home: home, full: full) },
            plan: { ExecutorPlanBuilder().plan(for: $0) },
            execute: { plan, dryRun in await makeLiveExecutor(home: home).run(plan, dryRun: dryRun) },
            manualRefusal: { ManualTrash.refusal(for: $0, home: home, safetyGuard: ExecutorFactory.standardGuard(home: home)) },
            record: { await liveRecord(home: home) }
        )
    }

    /// The daily sample on this machine: the files the app itself writes to.
    private static func liveRecord(home: URL) async -> DailyRecord.Outcome {
        guard let historyURL = try? HistoryStore.defaultFileURL() else { return .incomplete }
        let reporter = HealthReporter(history: HistoryStore(fileURL: historyURL))
        return await DailyRecord(
            stateStore: BackgroundScanStateStore(fileURL: BackgroundScanStateStore.defaultFileURL),
            recordFreeSpace: { _ = try await reporter.report() },
            quickScan: {
                let findings = try await liveScan(home: home, full: false).findings
                try reporter.recordScan(ruleBytes: BackgroundQuickScan.ruleBytes(findings))
                return findings
            }
        ).run()
    }

    /// The delete engine for this machine, built only when a plan is run or dry run.
    static func makeLiveExecutor(home: URL) -> Executor {
        ExecutorFactory.executor(home: home)
    }

    private static func liveScan(home: URL, full: Bool) async throws -> CLIScanResult {
        let catalog = try RuleCatalog.bundled()
        let ignore = try IgnoreList.load(from: IgnoreList.defaultLocation(home: home))
        let mode: ScanMode = full ? .full : .quick(roots: BackgroundQuickScan.quickRoots(rules: catalog.rules, home: home))
        var finished: SizeTree?
        for await event in DiskScanner().scan(home, mode: mode) {
            if case .finished(let tree) = event { finished = tree }
        }
        guard let tree = finished else { throw CLIError("the scan did not finish") }
        let evaluation = await RuleEngine(catalog: catalog, ignore: ignore, home: home).evaluate(tree)
        return CLIScanResult(findings: evaluation.findings, unavailable: evaluation.unavailable, skipped: tree.skipped, tree: tree)
    }
}
