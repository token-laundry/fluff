import Foundation

/// Turns the findings a user selected into the plan shown on the confirmation sheet.
///
/// Building a plan only reads the findings. Nothing on disk is looked at or changed, apart
/// from asking whether a rule's cleanup tool is installed.
public struct ExecutorPlanBuilder: Sendable {
    /// A plan, plus the rules that could not be planned.
    public struct Output: Sendable, Equatable {
        public let plan: CleanPlan
        /// Ids of selected rules that produced no action: the rule's tool is not installed
        /// and there is no fallback, or the finding has nothing to remove.
        public let unavailableRuleIDs: [String]

        public init(plan: CleanPlan, unavailableRuleIDs: [String]) {
            self.plan = plan
            self.unavailableRuleIDs = unavailableRuleIDs
        }
    }

    let isToolInstalled: @Sendable (String) -> Bool

    /// - Parameter isToolInstalled: Whether a bare tool name can be run. The default asks the
    ///   shared runner's fixed search directories, never `PATH`.
    public init(isToolInstalled: @escaping @Sendable (String) -> Bool = { ProcessCommandRunner().executable(for: $0) != nil }) {
        self.isToolInstalled = isToolInstalled
    }

    /// One action per path for `delete`, `trash` and `git-worktree` rules. One action for a `command` rule
    /// whose tool is installed, otherwise one action per path with the rule's fallback method.
    /// Findings keep their order, and so do the items inside a finding.
    public func plan(for findings: [Finding]) -> Output {
        var actions: [CleanAction] = []
        var unavailable: [String] = []
        for finding in findings {
            let planned = self.actions(for: finding)
            if planned.isEmpty {
                unavailable.append(finding.rule.id)
            }
            actions += planned
        }
        return Output(plan: CleanPlan(actions: actions), unavailableRuleIDs: unavailable)
    }

    private func actions(for finding: Finding) -> [CleanAction] {
        let rule = finding.rule
        switch rule.remove.kind {
        case .delete, .trash, .gitWorktree:
            // For a worktree the action carries the path alone. The main repository and the
            // argument list are worked out by the delete engine when it runs.
            return pathActions(for: finding, method: rule.remove.kind)
        case .command:
            if let command = rule.remove.command, let tool = command.first, isToolInstalled(tool) {
                return [
                    CleanAction(ruleID: rule.id, method: .command, target: .command(command), estimatedBytes: finding.bytes)
                ]
            }
            guard let fallback = rule.remove.fallback, fallback != .command, fallback != .gitWorktree else { return [] }
            return pathActions(for: finding, method: fallback)
        }
    }

    private func pathActions(for finding: Finding, method: RemovalMethod) -> [CleanAction] {
        finding.items.map { item in
            CleanAction(
                ruleID: finding.rule.id,
                method: method,
                target: .path(item.url, inode: item.inode),
                estimatedBytes: item.bytes
            )
        }
    }
}
