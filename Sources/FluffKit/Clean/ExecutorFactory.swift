import AppKit
import Foundation

/// The applications running on this machine, for the guard.
public enum SystemRunningApps {
    /// Reads the list from `NSWorkspace`. Only reads.
    public static let provider: RunningAppsProvider = {
        NSWorkspace.shared.runningApplications.map {
            RunningApp(bundleID: $0.bundleIdentifier, name: $0.localizedName)
        }
    }
}

/// Builds the executor the app and the CLI use, so both clean with the same guard, the same
/// catalog and the same action log.
public enum ExecutorFactory {
    /// The guard for `home` with the standard denylist, the running applications of this
    /// machine and `git ls-files` as the tracked files check.
    public static func standardGuard(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        runningApps: @escaping RunningAppsProvider = SystemRunningApps.provider,
        gitCheck: any GitTrackedChecking = GitLsFilesCheck(),
        worktrees: any GitWorktreeInspecting = GitWorktreeCommands()
    ) -> Guard {
        Guard(home: home, denylist: .standard, runningApps: runningApps, gitCheck: gitCheck, worktrees: worktrees)
    }

    /// The executor for `home`.
    ///
    /// With the defaults it loads the bundled rule catalog and `ignore.json` of `home` at the
    /// start of every run, writes to `Library/Logs/Fluff/actions.jsonl` below `home`, moves
    /// items to the real Trash and runs cleanup commands for real. Tests pass a temporary
    /// directory as `home` and fakes for the rest.
    ///
    /// - Parameters:
    ///   - home: The home directory that is cleaned. Nothing outside it is ever touched.
    ///   - inputs: Loads the rule catalog and the ignore list. Nil loads the bundled catalog and
    ///     the ignore list of `home`.
    ///   - log: Where actions are recorded. Nil is the default log below `home`.
    public static func executor(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        inputs: ExecutorInputsLoader? = nil,
        log: ActionLog? = nil,
        runningApps: @escaping RunningAppsProvider = SystemRunningApps.provider,
        gitCheck: any GitTrackedChecking = GitLsFilesCheck(),
        worktrees: (any GitWorktreeInspecting)? = nil,
        trash: any TrashMoving = TrashFileManagerMover(),
        runner: any CommandRunning = ProcessCommandRunner(),
        capacity: any VolumeCapacityReading = VolumeInfo()
    ) -> Executor {
        Executor(
            safetyGuard: standardGuard(
                home: home, runningApps: runningApps, gitCheck: gitCheck,
                worktrees: worktrees ?? GitWorktreeCommands(runner: runner)),
            inputs: inputs ?? { try ExecutorInputs.load(home: home) },
            log: log ?? ActionLog(fileURL: ActionLog.defaultFileURL(home: home)),
            trash: trash,
            runner: runner,
            capacity: capacity
        )
    }
}
