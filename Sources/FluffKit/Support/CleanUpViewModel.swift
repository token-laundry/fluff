import Foundation
import Observation

/// Runs an approved plan and reports what was measured. The executor is the real one.
public protocol CleanUpRunning: Sendable {
    /// Runs the plan in order. `onResult` is called after each action.
    func run(
        _ plan: CleanPlan,
        dryRun: Bool,
        onResult: @escaping @Sendable (ActionResult) -> Void
    ) async -> ExecutorReport
}

extension Executor: CleanUpRunning {}

/// One action as the confirmation sheet lists it.
public struct CleanUpPlanRow: Sendable, Equatable, Identifiable {
    public var id: UUID { action.id }
    /// The action itself, exactly as the executor receives it.
    public let action: CleanAction
    /// `Finding.id` of the finding this action comes from. One rule can have several findings.
    public let findingID: String
    /// The finding's title: the rule name, with the variant when the rule has several findings.
    public let ruleName: String
    /// The exact path, with home written as `~`, or the exact command line.
    public let target: String
    /// What is gone for good when this action runs. Nil when nothing is.
    public let dataLoss: String?
    /// What the scan learned about this one item, from `Item.note`. Nil for most rows.
    public let note: String?

    public var methodTitle: String { CleanUpText.methodTitle(action.method) }

    public init(action: CleanAction, findingID: String, ruleName: String, target: String, dataLoss: String?, note: String? = nil) {
        self.action = action
        self.findingID = findingID
        self.ruleName = ruleName
        self.target = target
        self.dataLoss = dataLoss
        self.note = note
    }
}

/// The state of the confirmation sheet: the plan, its rows and whether it may run.
public struct CleanUpConfirmation: Sendable, Equatable {
    /// One row per action that was planned, in plan order. Fixed once the sheet is up: the
    /// sheet can only leave rows out, it never adds or changes one.
    public let rows: [CleanUpPlanRow]
    /// Ids of the rows the user unticked on the sheet. They are shown and do not run.
    public private(set) var skipped: Set<UUID> = []
    /// Titles of selected findings that are not in the plan because their tool is not installed
    /// or they have nothing to remove.
    public let unavailableRuleNames: [String]
    /// The "I understand this cannot be undone" checkbox.
    public var acknowledgedDataLoss = false

    /// Plans every finding, those that lose data first and otherwise in the order given, so
    /// the sheet opens with the warnings in view. The plan is built finding by finding, so
    /// each action is tied to its finding and not only to its rule.
    public init(findings: [Finding], builder: ExecutorPlanBuilder, home: URL) {
        var rows: [CleanUpPlanRow] = []
        var unavailable: [String] = []
        let ordered = findings.filter { $0.dataLoss != nil } + findings.filter { $0.dataLoss == nil }
        for finding in ordered {
            let actions = builder.plan(for: [finding]).plan.actions
            if actions.isEmpty {
                unavailable.append(CleanUpText.title(finding))
            }
            rows += actions.map { action in
                CleanUpPlanRow(
                    action: action,
                    findingID: finding.id,
                    ruleName: CleanUpText.title(finding),
                    target: CleanUpText.target(action.target, home: home),
                    dataLoss: finding.dataLoss,
                    note: finding.note(for: action)
                )
            }
        }
        self.rows = rows
        unavailableRuleNames = unavailable
    }

    /// The plan the executor receives when the user confirms: the ticked rows, in order.
    public var plan: CleanPlan { CleanPlan(actions: included.map(\.action)) }

    /// The rows that are ticked. Every row is, until the user unticks one.
    public var included: [CleanUpPlanRow] { rows.filter { !skipped.contains($0.id) } }

    public func isIncluded(_ row: CleanUpPlanRow) -> Bool { !skipped.contains(row.id) }

    /// Ticks or unticks one row of the sheet. Ticking a row that loses data clears the
    /// acknowledgement, so the box is ticked with that row in the plan.
    public mutating func setIncluded(_ id: UUID, _ isIncluded: Bool) {
        guard let row = rows.first(where: { $0.id == id }) else { return }
        if isIncluded {
            guard skipped.remove(id) != nil else { return }
            if row.dataLoss != nil { acknowledgedDataLoss = false }
        } else {
            skipped.insert(id)
        }
    }

    /// True while no row is unticked.
    public var allIncluded: Bool { skipped.isEmpty }

    /// Ticks or unticks every row at once. Ticking them clears the acknowledgement when a
    /// row that loses data comes back.
    public mutating func setAllIncluded(_ isIncluded: Bool) {
        if isIncluded {
            if rows.contains(where: { skipped.contains($0.id) && $0.dataLoss != nil }) { acknowledgedDataLoss = false }
            skipped = []
        } else {
            skipped = Set(rows.map(\.id))
        }
    }

    /// Ids of the findings with at least one unticked row. They are not gone after the run.
    public var findingIDsWithSkippedRows: Set<String> {
        Set(rows.filter { skipped.contains($0.id) }.map(\.findingID))
    }

    /// True when the plan holds an action that loses data. The checkbox is shown only then.
    public var requiresDataLossAcknowledgement: Bool {
        included.contains { $0.dataLoss != nil }
    }

    /// Titles of the findings in the plan that lose data, each once, in plan order.
    public var dataLossRuleNames: [String] {
        var seen: Set<String> = []
        return included.filter { $0.dataLoss != nil && seen.insert($0.findingID).inserted }.map(\.ruleName)
    }

    /// Number of findings the plan covers.
    public var findingCount: Int {
        Set(included.map(\.findingID)).count
    }

    /// Whether the destructive button is enabled.
    public var canRun: Bool {
        !plan.actions.isEmpty && (!requiresDataLossAcknowledgement || acknowledgedDataLoss)
    }

    public var estimatedBytes: Int64 {
        plan.actions.reduce(0) { $0 + $1.estimatedBytes }
    }

    /// The rows in the groups the sheet shows: what loses data for good first, then by method.
    /// Every row is in exactly one group, so a long plan reads as a few counted sections.
    public var groups: [CleanUpActionGroup] {
        var result: [CleanUpActionGroup] = []
        let lossy = rows.filter { $0.dataLoss != nil }
        if !lossy.isEmpty {
            result.append(CleanUpActionGroup(id: "dataLoss", title: "Loses data for good", isDataLoss: true, rows: lossy))
        }
        for method in [RemovalMethod.delete, .command, .gitWorktree, .trash] {
            let matching = rows.filter { $0.dataLoss == nil && $0.action.method == method }
            guard !matching.isEmpty else { continue }
            result.append(
                CleanUpActionGroup(
                    id: method.rawValue, title: CleanUpText.groupTitle(method), isDataLoss: false, rows: matching))
        }
        return result
    }

    /// The methods the plan uses, for the wording of the destructive button.
    public var methods: Set<RemovalMethod> { Set(included.map(\.action.method)) }
}

/// One section of the confirmation sheet.
public struct CleanUpActionGroup: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let isDataLoss: Bool
    public let rows: [CleanUpPlanRow]

    public var estimatedBytes: Int64 { rows.reduce(0) { $0 + $1.action.estimatedBytes } }
}

/// What a finished run did, for the results view.
public struct CleanUpOutcome: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public var id: UUID { row.id }
        public let row: CleanUpPlanRow
        /// Nil when the run was stopped before this action.
        public let outcome: ActionOutcome?

        public var text: String { CleanUpText.outcome(outcome, method: row.action.method) }
        public var succeeded: Bool { outcome == .done }
    }

    /// One row per action of the approved plan, in plan order. Rows unticked on the sheet
    /// were never part of it and are not listed.
    public let rows: [Row]
    /// Growth of the volume's free space over the run. Nil when it could not be read.
    public let freedNow: Int64?
    /// Measured size of what went to the Trash. Freed when the Trash is emptied.
    public let movedToTrash: Int64

    public init(confirmation: CleanUpConfirmation, report: ExecutorReport) {
        let outcomes = Dictionary(
            report.results.map { ($0.action.id, $0.outcome) }, uniquingKeysWith: { first, _ in first }
        )
        rows = confirmation.included.map { Row(row: $0, outcome: outcomes[$0.id]) }
        freedNow = report.freedNow
        movedToTrash = report.movedToTrash
    }

    /// Paths the run removed or moved to the Trash. The lists drop them.
    public var removedURLs: [URL] {
        rows.compactMap { row in
            guard row.succeeded, case .path(let url, _) = row.row.action.target else { return nil }
            return url
        }
    }

    public var doneCount: Int { rows.filter(\.succeeded).count }
    public var problemCount: Int { rows.count - doneCount }

    /// Ids of findings whose every action was carried out. They are gone.
    public var resolvedFindingIDs: Set<String> {
        let failed = Set(rows.filter { !$0.succeeded }.map(\.row.findingID))
        return Set(rows.map(\.row.findingID)).subtracting(failed)
    }
}

/// Everything behind the Clean up screen: the list, the selection, the confirmation sheet,
/// the run and its results.
///
/// The cleaner is private and is called from exactly one place, `confirm()`, which only works
/// while the confirmation sheet is up and its destructive button is enabled. The plan it
/// passes on is the one the sheet shows.
@MainActor
@Observable
public final class CleanUpViewModel {
    public enum Phase: Sendable, Equatable {
        /// The list. Nothing is planned.
        case choosing
        /// The confirmation sheet is up.
        case confirming
        /// The approved plan is running.
        case running
        /// The run ended and the results are shown.
        case finished
    }

    // MARK: State

    public private(set) var findings: [Finding] = []
    /// Shows one tier only. Nil shows all. Hidden findings are not part of the selection total
    /// and never reach a plan.
    public var tierFilter: Tier? {
        didSet { if tierFilter != oldValue { refreshPlannedActionCount() } }
    }
    public private(set) var selection = CleanUpSelection()
    public private(set) var phase: Phase = .choosing
    /// Set while the sheet is up and kept until the results are dismissed.
    public private(set) var confirmation: CleanUpConfirmation?
    /// Actions finished so far in the running plan.
    public private(set) var completedCount = 0
    public private(set) var outcome: CleanUpOutcome?
    /// Why the last "Never suggest this" failed. Nil when it worked.
    public private(set) var ignoreError: String?
    /// Number of actions the current selection turns into.
    public private(set) var plannedActionCount = 0

    /// Called with the `Finding.id` of findings that are gone: cleaned or ignored.
    public var onFindingsRemoved: (@MainActor (Set<String>) -> Void)?
    /// Called once when a run ends, whatever its results, so the owner can read the disk again.
    public var onRunFinished: (@MainActor () -> Void)?

    // MARK: Dependencies

    public let home: URL
    private let cleaner: (any CleanUpRunning)?
    private let planBuilder: ExecutorPlanBuilder
    private let ignoreRule: @Sendable (String) throws -> Void
    private var runTask: Task<Void, Never>?
    /// Ids of the findings the sheet was opened for with only some of their paths.
    private var reviewedInPart: Set<String> = []

    /// - Parameters:
    ///   - cleaner: Runs approved plans. Nil when this build cannot clean.
    ///   - planBuilder: Turns selected findings into actions.
    ///   - home: The home folder, for showing paths as `~/...`.
    ///   - ignoreRule: Adds a rule id to `ignore.json`.
    public init(
        cleaner: (any CleanUpRunning)?,
        planBuilder: ExecutorPlanBuilder = ExecutorPlanBuilder(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        ignoreRule: @escaping @Sendable (String) throws -> Void
    ) {
        self.cleaner = cleaner
        self.planBuilder = planBuilder
        self.home = home
        self.ignoreRule = ignoreRule
    }

    // MARK: List

    public var canClean: Bool { cleaner != nil }

    /// Finds out why a finding cannot be cleaned right now. Nil in builds without it.
    public var blockers: CleanUpBlockers? {
        didSet { refreshBlockers() }
    }
    /// Finding id to the reason it cannot be cleaned now. Blocked findings are shown, cannot
    /// be ticked, and count neither in the totals nor in the plan.
    public private(set) var blocked: [String: String] = [:]

    /// Ids of findings no action can be planned for. They are left out of every total.
    public private(set) var unplannable: Set<String> = []

    public func blocker(for finding: Finding) -> String? { blocked[finding.id] }

    /// Ids of findings whose paths can be ticked one by one: the plan holds one action per
    /// path. A finding that a single command cleans is all or nothing.
    public private(set) var pickable: Set<String> = []

    public func canPickPaths(_ finding: Finding) -> Bool { pickable.contains(finding.id) }

    private func hasOneActionPerPath(_ finding: Finding) -> Bool {
        guard finding.items.count > 1 else { return false }
        let actions = planBuilder.plan(for: [finding]).plan.actions
        return actions.count == finding.items.count
            && actions.allSatisfy { if case .path = $0.target { true } else { false } }
    }

    /// Asks again which findings are blocked: apps are started and quit while the list is open.
    public func refreshBlockers() {
        var next: [String: String] = [:]
        var missing: Set<String> = []
        if let blockers {
            for finding in findings {
                if let reason = blockers.reason(for: finding) { next[finding.id] = reason }
                if blockers.cannotBePlanned(finding) { missing.insert(finding.id) }
            }
        }
        blocked = next
        unplannable = missing
        pickable = Set(findings.filter(hasOneActionPerPath).map(\.id))
        refreshPlannedActionCount()
    }

    /// How old a scan may be before a plan can no longer be built or run from it.
    public static let maxScanAge: TimeInterval = 24 * 60 * 60
    /// When the scan behind the findings finished. The owner sets it with every scan.
    public var scannedAt: Date?
    /// The clock, replaceable in tests.
    public var now: @MainActor () -> Date = { Date() }

    /// Whether the findings come from a scan too old to act on. The disk has moved on since,
    /// so the app asks for a new scan instead of planning from old sizes and paths.
    public var scanIsTooOld: Bool {
        guard let scannedAt else { return false }
        return now().timeIntervalSince(scannedAt) > Self.maxScanAge
    }

    public var groups: [CleanUpGroup] {
        CleanUpList.groups(findings, filter: tierFilter)
    }

    /// Tiers that have findings, for the filter control.
    public var availableTiers: [Tier] {
        CleanUpList.groups(findings).map(\.tier)
    }

    private var visibleFindings: [Finding] {
        CleanUpList.visible(findings, filter: tierFilter)
    }

    /// The ticked findings the list shows right now, in list order. This is what gets planned.
    public var selectedFindings: [Finding] {
        selection.selected(in: visibleFindings.filter { blocked[$0.id] == nil })
    }

    public var totals: CleanUpTotals {
        selection.totals(in: visibleFindings.filter { blocked[$0.id] == nil })
    }

    /// Whether the button that opens the confirmation sheet is enabled.
    public var canReview: Bool {
        canClean && phase == .choosing && plannedActionCount > 0 && !scanIsTooOld
    }

    /// Takes in the findings of a scan. Choices for findings that are still there are kept.
    public func setFindings(_ newFindings: [Finding]) {
        findings = newFindings
        selection.reconcile(with: newFindings)
        refreshBlockers()
    }

    public func isSelected(_ finding: Finding) -> Bool {
        selection.contains(finding.id)
    }

    public func setSelected(_ finding: Finding, _ isSelected: Bool) {
        guard phase == .choosing, blocked[finding.id] == nil else { return }
        selection.set(finding.id, selected: isSelected)
        refreshPlannedActionCount()
    }

    /// Whether `finding` is ticked with some of its paths left out.
    public func isPartlySelected(_ finding: Finding) -> Bool {
        selection.isPartial(finding)
    }

    public func isSelected(_ item: Item, in finding: Finding) -> Bool {
        selection.contains(item: item.id, of: finding)
    }

    /// Ticks or unticks one path of a finding whose paths can be picked.
    public func setSelected(_ item: Item, in finding: Finding, _ isSelected: Bool) {
        guard phase == .choosing, blocked[finding.id] == nil, pickable.contains(finding.id) else { return }
        selection.set(item: item.id, of: finding, selected: isSelected)
        refreshPlannedActionCount()
    }

    public func isAllSelected(_ group: CleanUpGroup) -> Bool {
        selection.containsAll(group.findings)
    }

    public func setAll(in group: CleanUpGroup, selected isSelected: Bool) {
        guard phase == .choosing else { return }
        selection.setAll(group.findings, selected: isSelected)
        refreshPlannedActionCount()
    }

    /// "Never suggest this": writes the rule to `ignore.json` and drops every finding of that rule.
    public func ignore(_ finding: Finding) {
        guard phase == .choosing else { return }
        do {
            try ignoreRule(finding.rule.id)
            ignoreError = nil
            removeFindings(Set(findings.filter { $0.rule.id == finding.rule.id }.map(\.id)))
        } catch {
            ignoreError = "Could not save the ignore list, so \(CleanUpText.title(finding)) stays in the list."
        }
    }

    public func clearIgnoreError() {
        ignoreError = nil
    }

    // MARK: Confirmation

    /// Builds the plan from the visible selection and opens the confirmation sheet.
    public func review() {
        refreshBlockers()
        guard canReview else { return }
        let chosen = selectedFindings
        let pending = CleanUpConfirmation(findings: chosen, builder: planBuilder, home: home)
        guard !pending.plan.actions.isEmpty else { return }
        reviewedInPart = Set(chosen.filter { selection.isPartial($0) }.map(\.id))
        confirmation = pending
        outcome = nil
        completedCount = 0
        phase = .confirming
    }

    /// Whether `reviewManualTrash` would open the sheet for `item`: the build can clean,
    /// nothing else is planned or running, and the item lies below home with a known inode.
    public func canReviewManualTrash(_ item: Item) -> Bool {
        canReviewManualTrash([item])
    }

    /// The same for several items that would go into one plan. False when any of them could
    /// not be planned, so the sheet never lists fewer files than were picked.
    public func canReviewManualTrash(_ items: [Item]) -> Bool {
        canClean && phase == .choosing && !scanIsTooOld && ManualTrash.finding(for: items, home: home) != nil
    }

    /// Explore's "Move to Trash": plans one Trash action for the picked item and opens the same
    /// confirmation sheet. Nothing runs before `confirm()`. The Clean up selection is untouched.
    public func reviewManualTrash(_ item: Item) {
        reviewManualTrash([item])
    }

    /// "Move to Trash" for several picked files, as the Files lists offer it: one plan with one
    /// Trash action per item, on the same confirmation sheet. Nothing runs before `confirm()`.
    public func reviewManualTrash(_ items: [Item]) {
        guard canReviewManualTrash(items), let finding = ManualTrash.finding(for: items, home: home) else { return }
        let pending = CleanUpConfirmation(findings: [finding], builder: planBuilder, home: home)
        guard pending.plan.actions.count == finding.items.count else { return }
        reviewedInPart = []
        confirmation = pending
        outcome = nil
        completedCount = 0
        phase = .confirming
    }

    /// The "I understand this cannot be undone" checkbox.
    public func setAcknowledgedDataLoss(_ acknowledged: Bool) {
        guard phase == .confirming else { return }
        confirmation?.acknowledgedDataLoss = acknowledged
    }

    /// Ticks or unticks one action on the sheet. Unticked actions stay listed and do not run.
    public func setIncluded(_ row: CleanUpPlanRow, _ isIncluded: Bool) {
        guard phase == .confirming else { return }
        confirmation?.setIncluded(row.id, isIncluded)
    }

    /// Ticks or unticks every action on the sheet.
    public func setAllIncluded(_ isIncluded: Bool) {
        guard phase == .confirming else { return }
        confirmation?.setAllIncluded(isIncluded)
    }

    /// Closes the sheet without running anything.
    public func cancelReview() {
        guard phase == .confirming else { return }
        confirmation = nil
        phase = .choosing
    }

    /// Whether the destructive button is enabled.
    public var canConfirm: Bool {
        phase == .confirming && canClean && !scanIsTooOld && (confirmation?.canRun ?? false)
    }

    /// The destructive button. Runs the plan the sheet shows, and nothing else.
    public func confirm() {
        guard canConfirm, let cleaner, let confirmation else { return }
        reviewedInPart.formUnion(confirmation.findingIDsWithSkippedRows)
        phase = .running
        completedCount = 0
        let onResult: @Sendable (ActionResult) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .running else { return }
                self.completedCount += 1
            }
        }
        runTask = Task { [weak self] in
            let report = await cleaner.run(confirmation.plan, dryRun: false, onResult: onResult)
            guard let self else { return }
            self.outcome = CleanUpOutcome(confirmation: confirmation, report: report)
            self.completedCount = report.results.count
            self.phase = .finished
            self.runTask = nil
            self.onRunFinished?()
        }
    }

    /// Stops the run before its next action. Actions already done stay done.
    public func stop() {
        guard phase == .running else { return }
        runTask?.cancel()
    }

    /// Waits for a running plan to end. For tests.
    public func waitForRun() async {
        await runTask?.value
    }

    /// Closes the results and drops the findings that were cleaned completely.
    public func dismissResults() {
        guard phase == .finished else { return }
        // A finding that ran with only some of its paths is not gone: it stays with the rest.
        let resolved = (outcome?.resolvedFindingIDs ?? []).subtracting(reviewedInPart)
        let removed = Set((outcome?.removedURLs ?? []).map(\.standardizedFileURL))
        let inPart = reviewedInPart
        confirmation = nil
        outcome = nil
        completedCount = 0
        reviewedInPart = []
        phase = .choosing
        removeFindings(resolved)
        guard !inPart.isEmpty else { return }
        for id in inPart { selection.set(id, selected: false) }
        setFindings(
            findings.map { finding in
                guard inPart.contains(finding.id) else { return finding }
                return finding.excluding(Set(finding.items.filter { removed.contains($0.url.standardizedFileURL) }.map(\.id)))
            })
    }

    // MARK: Private

    private func removeFindings(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        setFindings(findings.filter { !ids.contains($0.id) })
        onFindingsRemoved?(ids)
    }

    private func refreshPlannedActionCount() {
        plannedActionCount = planBuilder.plan(for: selectedFindings).plan.actions.count
    }
}
