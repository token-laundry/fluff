import Foundation

/// What the executor needs loaded before it may run: the rule catalog and the ignore list.
public struct ExecutorInputs: Sendable, Equatable {
    public let rules: [Rule]
    public let ignoreList: IgnoreList

    public init(rules: [Rule], ignoreList: IgnoreList) {
        self.rules = rules
        self.ignoreList = ignoreList
    }

    /// The bundled catalog and `ignore.json` for `home`. Throws when either cannot be loaded.
    public static func load(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> ExecutorInputs {
        ExecutorInputs(
            rules: try RuleCatalog.bundled().rules,
            ignoreList: try IgnoreList.load(from: IgnoreList.defaultLocation(home: home))
        )
    }
}

/// Loads the catalog and the ignore list. When it throws, the executor refuses every action.
public typealias ExecutorInputsLoader = @Sendable () throws -> ExecutorInputs

/// What one run did.
public struct ExecutorReport: Sendable, Equatable {
    /// One result per action, in plan order. Shorter than the plan when the run was cancelled.
    public let results: [ActionResult]
    public let dryRun: Bool
    /// Growth of the volume's free space over the run, never negative. Zero when nothing was
    /// carried out, nil when the free space could not be read.
    public let freedNow: Int64?
    /// Measured size of what was moved to the Trash. Freed when the Trash is emptied.
    public let movedToTrash: Int64

    public init(results: [ActionResult], dryRun: Bool, freedNow: Int64?, movedToTrash: Int64) {
        self.results = results
        self.dryRun = dryRun
        self.freedNow = freedNow
        self.movedToTrash = movedToTrash
    }
}

/// Carries out a plan the user approved. The only component that removes anything.
///
/// - Every action is checked by the guard immediately before it is carried out. A refused
///   action is skipped and reported, and the run continues with the next one.
/// - Nothing runs when the rule catalog or the ignore list cannot be loaded, or when the
///   action log cannot be written.
/// - Every action is appended to the action log, including refusals and dry runs.
/// - A dry run does everything except the action itself: no file is removed or moved and no
///   command is run. Its log lines are marked as dry.
public struct Executor: Cleaning {
    let safetyGuard: Guard
    let loadInputs: ExecutorInputsLoader
    let log: ActionLog
    let trash: any TrashMoving
    let runner: any CommandRunning
    let capacity: any VolumeCapacityReading
    let commandTimeout: TimeInterval
    let now: @Sendable () -> Date

    /// - Parameters:
    ///   - safetyGuard: Decides for every target. Its home directory is the one cleaned.
    ///   - inputs: Loads the rule catalog and the ignore list at the start of each run.
    ///   - log: Where actions are recorded.
    ///   - trash: Moves items to the Trash.
    ///   - runner: Runs cleanup commands, by tool name through its fixed lookup, without a shell.
    ///   - capacity: Reads the free space of the volume that holds home.
    ///   - commandTimeout: Seconds a cleanup command may run before it is stopped.
    public init(
        safetyGuard: Guard,
        inputs: @escaping ExecutorInputsLoader,
        log: ActionLog,
        trash: any TrashMoving = TrashFileManagerMover(),
        runner: any CommandRunning = ProcessCommandRunner(),
        capacity: any VolumeCapacityReading = VolumeInfo(),
        commandTimeout: TimeInterval = 600,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.safetyGuard = safetyGuard
        self.loadInputs = inputs
        self.log = log
        self.trash = trash
        self.runner = runner
        self.capacity = capacity
        self.commandTimeout = commandTimeout
        self.now = now
    }

    /// Runs the plan in order and yields one result per action. Ending the stream early
    /// stops the run before the next action.
    public func execute(_ plan: CleanPlan, dryRun: Bool) -> AsyncStream<ActionResult> {
        AsyncStream { continuation in
            let task = Task {
                _ = await run(plan, dryRun: dryRun) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Runs the plan in order and returns every result with the measured totals.
    /// `onResult` is called after each action, once it is in the log.
    public func run(
        _ plan: CleanPlan,
        dryRun: Bool,
        onResult: @escaping @Sendable (ActionResult) -> Void = { _ in }
    ) async -> ExecutorReport {
        let inputs = try? loadInputs()
        var logWritable = true
        do {
            try log.prepare()
        } catch {
            logWritable = false
        }

        let freeBefore = freeSpace()
        var results: [ActionResult] = []
        var movedToTrash: Int64 = 0
        var carriedOut = false

        for action in plan.actions {
            if Task.isCancelled { break }
            var step: Step
            if logWritable {
                step = await perform(action, inputs: inputs, dryRun: dryRun)
                do {
                    try log.append(entry(for: action, step: step, dryRun: dryRun))
                } catch {
                    // The action above is done and cannot be recorded. Nothing else is started.
                    logWritable = false
                }
            } else {
                step = Step(outcome: .failed("the action log cannot be written, so nothing was done"))
            }
            if step.outcome == .done, !dryRun {
                carriedOut = true
                if action.method == .trash {
                    movedToTrash += step.bytes ?? 0
                }
            }
            let result = ActionResult(action: action, outcome: step.outcome, trashURL: step.trashURL)
            results.append(result)
            onResult(result)
        }

        var freedNow: Int64? = 0
        if carriedOut {
            if let freeBefore, let freeAfter = freeSpace() {
                freedNow = max(0, freeAfter - freeBefore)
            } else {
                freedNow = nil
            }
        }
        return ExecutorReport(results: results, dryRun: dryRun, freedNow: freedNow, movedToTrash: movedToTrash)
    }

    // MARK: - One action

    /// What happened to one action, with what the log needs to know about it.
    struct Step {
        var outcome: ActionOutcome
        var detail: String?
        var resolvedPath: String?
        var bytes: Int64?
        var trashURL: URL?
        var inode: UInt64?
    }

    private func perform(_ action: CleanAction, inputs: ExecutorInputs?, dryRun: Bool) async -> Step {
        // The guard, immediately before the action. A missing catalog is refused in there.
        let resolvedPath: String?
        switch safetyGuard.check(action, catalog: inputs?.rules) {
        case .refused(let reason, let detail):
            return Step(outcome: .refused(reason), detail: detail)
        case .allowed(let path):
            resolvedPath = path
        }
        guard let inputs else {
            return Step(outcome: .refused(.catalogUnavailable), detail: "rule catalog is not loaded")
        }
        guard !inputs.ignoreList.ignores(ruleId: action.ruleID) else {
            return Step(outcome: .refused(.denylisted), detail: "rule is on the ignore list")
        }

        switch action.target {
        case .command(let arguments):
            return await runCommand(arguments, dryRun: dryRun)
        case .path(let url, let inode):
            guard let resolvedPath, let inode else {
                return Step(outcome: .refused(.identityChanged), detail: "guard returned no verified path")
            }
            let resolvedURL = URL(fileURLWithPath: resolvedPath)
            let home = URL(fileURLWithPath: safetyGuard.home)
            guard !inputs.ignoreList.ignores(url, home: home), !inputs.ignoreList.ignores(resolvedURL, home: home) else {
                return Step(outcome: .refused(.denylisted), detail: "path is on the ignore list", resolvedPath: resolvedPath)
            }
            var step = Step(outcome: .done, resolvedPath: resolvedPath, inode: inode)
            // Read-only: allocated bytes as they are right now. A symlink has no size of its own.
            step.bytes = FileSystemPathSizer.measure(resolvedURL)?.bytes ?? 0
            if dryRun { return step }

            switch action.method {
            case .delete:
                do throws(ExecutorRemovalError) {
                    try ExecutorRemoval.remove(resolvedPath: resolvedPath, expectedInode: inode)
                } catch .identityChanged {
                    step.outcome = .refused(.identityChanged)
                    step.detail = ExecutorRemovalError.identityChanged.message
                } catch {
                    step.outcome = .failed(error.message)
                    step.detail = error.message
                }
            case .trash:
                // The guard looked a moment ago. Look once more, so a swap in between is refused,
                // and hand over a URL that names the entry itself: for a symlink to a directory
                // a directory URL could be read as its destination.
                var current = stat()
                guard lstat(resolvedPath, &current) == 0, UInt64(current.st_ino) == inode else {
                    step.outcome = .refused(.identityChanged)
                    step.detail = ExecutorRemovalError.identityChanged.message
                    return step
                }
                let isDirectory = (current.st_mode & S_IFMT) == S_IFDIR
                let entryURL = URL(fileURLWithPath: resolvedPath, isDirectory: isDirectory)
                do {
                    let location = try trash.moveToTrash(entryURL)
                    step.trashURL = location
                    var info = stat()
                    if lstat(location.path, &info) == 0 {
                        step.inode = UInt64(info.st_ino)
                    }
                } catch {
                    step.outcome = .failed(TrashFailure.message(for: error))
                    step.detail = String(describing: error)
                }
            case .command:
                step.outcome = .refused(.outsideRuleRoot)
                step.detail = "a path cannot be removed with the command method"
            }
            return step
        }
    }

    private func runCommand(_ arguments: [String], dryRun: Bool) async -> Step {
        guard let tool = arguments.first, !tool.isEmpty, !tool.contains("/") else {
            return Step(outcome: .refused(.outsideRuleRoot), detail: "command does not start with a bare tool name")
        }
        if dryRun { return Step(outcome: .done) }

        let freeBefore = freeSpace()
        let command = Command(.tool(tool), arguments: Array(arguments.dropFirst()), timeout: commandTimeout)
        let output: CommandOutput
        do {
            output = try await runner.runInBackground(command)
        } catch CommandRunnerError.toolNotFound {
            return Step(outcome: .failed("\(tool) is not installed"))
        } catch CommandRunnerError.timedOut {
            return Step(outcome: .failed("\(tool) took too long and was stopped"))
        } catch {
            return Step(outcome: .failed("\(tool) could not be started"), detail: String(describing: error))
        }
        guard output.exitCode == 0 else {
            return Step(outcome: .failed("\(tool) exited with code \(output.exitCode)"))
        }
        var step = Step(outcome: .done)
        if let freeBefore, let freeAfter = freeSpace() {
            step.bytes = max(0, freeAfter - freeBefore)
        }
        return step
    }

    // MARK: - Helpers

    private func freeSpace() -> Int64? {
        try? capacity.capacity(of: URL(fileURLWithPath: safetyGuard.home, isDirectory: true)).available
    }

    private func entry(for action: CleanAction, step: Step, dryRun: Bool) -> ActionLogEntry {
        var path: String?
        var command: [String]?
        switch action.target {
        case .path(let url, _): path = step.resolvedPath ?? url.path(percentEncoded: false)
        case .command(let arguments): command = arguments
        }
        let result: ActionLogResult
        var reason: String?
        var detail = step.detail
        switch step.outcome {
        case .done:
            result = dryRun ? .planned : .done
        case .refused(let refusal):
            result = .refused
            reason = refusal.rawValue
        case .failed(let message):
            result = .failed
            detail = detail ?? message
        }
        return ActionLogEntry(
            time: now(),
            actionID: action.id,
            ruleID: action.ruleID,
            method: ActionLogMethod(action.method),
            path: path,
            command: command,
            estimatedBytes: action.estimatedBytes,
            bytes: step.bytes,
            result: result,
            reason: reason,
            detail: detail,
            dryRun: dryRun,
            trashPath: step.trashURL?.path(percentEncoded: false),
            inode: step.inode ?? action.targetInode,
            restores: nil
        )
    }
}

extension CleanAction {
    fileprivate var targetInode: UInt64? {
        if case .path(_, let inode) = target { return inode }
        return nil
    }
}
