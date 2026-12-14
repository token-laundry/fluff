import Foundation

/// What a single action acts on.
public enum CleanTarget: Sendable, Equatable {
    /// A file or directory, with the inode recorded at scan time.
    case path(URL, inode: UInt64?)
    /// An executable and its arguments. Never run through a shell.
    case command([String])
}

/// One step of a cleanup, exactly as shown to the user for approval.
public struct CleanAction: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let ruleID: String
    public let method: RemovalMethod
    public let target: CleanTarget
    /// Size seen at scan time. The real figure is measured after the action.
    public let estimatedBytes: Int64

    public init(id: UUID = UUID(), ruleID: String, method: RemovalMethod, target: CleanTarget, estimatedBytes: Int64) {
        self.id = id
        self.ruleID = ruleID
        self.method = method
        self.target = target
        self.estimatedBytes = estimatedBytes
    }
}

/// The set of actions a user approved. Nothing outside the plan is touched.
public struct CleanPlan: Sendable, Equatable {
    public let actions: [CleanAction]

    public init(actions: [CleanAction]) {
        self.actions = actions
    }
}

/// Why the guard refused a target.
public enum RefusalReason: String, Sendable, Codable, CaseIterable {
    case outsideHome
    case outsideRuleRoot
    case denylisted
    case symlinkEscape
    case containsGitTrackedFiles
    case identityChanged
    case owningAppRunning
    case catalogUnavailable
}

/// How an action ended.
public enum ActionOutcome: Sendable, Equatable {
    case done
    /// The guard refused it. Nothing was changed.
    case refused(RefusalReason)
    case failed(String)
}

/// The result of one action.
public struct ActionResult: Sendable, Equatable {
    public let action: CleanAction
    public let outcome: ActionOutcome
    /// Where the item went, when the method was `trash`. Needed for restore.
    public let trashURL: URL?

    public init(action: CleanAction, outcome: ActionOutcome, trashURL: URL? = nil) {
        self.action = action
        self.outcome = outcome
        self.trashURL = trashURL
    }
}

/// The only component allowed to remove anything.
public protocol Cleaning: Sendable {
    /// Runs the plan in order, one result per action. With `dryRun` the guard still runs
    /// and results are reported, but nothing is changed.
    func execute(_ plan: CleanPlan, dryRun: Bool) -> AsyncStream<ActionResult>
}
