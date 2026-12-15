import Foundation

/// Moving items the user picked in Explore or in the Files lists to the Trash.
///
/// No catalog rule covers such an item, so a plan of them gets a rule of its own for the length
/// of one run: tier Manual, removal by Trash only, and its roots are exactly the picked paths. The
/// plan then takes the same way as every other cleanup: confirmation sheet, executor, guard,
/// action log. The guard still refuses anything outside home, on the denylist, behind a
/// symlink, changed since the scan, tracked by git or owned by a running app, and it refuses
/// any method but Trash because the rule declares no other.
public enum ManualTrash {
    /// Rule id in plans, the action log and History.
    public static let ruleID = "explore.manual-trash"
    /// Shown on the confirmation sheet and in History.
    public static let ruleName = "Picked by you"

    /// The rule for one run. Its roots are `urls` and nothing else. Nil when none of them lies
    /// strictly below `home`.
    public static func rule(for urls: [URL], home: URL) -> Rule? {
        var seen: Set<String> = []
        let patterns = urls.compactMap { pattern(for: $0, home: home) }.filter { seen.insert($0).inserted }
        guard !patterns.isEmpty else { return nil }
        return Rule(
            id: ruleID,
            name: ruleName,
            category: .system,
            tier: .manual,
            detect: Detect(kind: .paths, paths: patterns),
            remove: Removal(kind: .trash),
            why: "You picked this item yourself, in Explore or in Files. No cleanup rule recommends removing it.",
            restore: "Put it back from History or from the Trash, until the Trash is emptied."
        )
    }

    /// `~/` plus the path of `url` below `home`, with glob characters escaped so the pattern
    /// names this one item. Nil for home itself, for anything outside it and for a path with
    /// `.` or `..` in it.
    public static func pattern(for url: URL, home: URL) -> String? {
        guard url.isFileURL else { return nil }
        let path = trimmed(url.path(percentEncoded: false))
        let homePath = trimmed(home.path(percentEncoded: false))
        guard !homePath.isEmpty, homePath != "/", path.hasPrefix(homePath + "/") else { return nil }
        let parts = path.dropFirst(homePath.count + 1).split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.isEmpty, !parts.contains("."), !parts.contains("..") else { return nil }
        return "~/" + parts.map { escaped(String($0)) }.joined(separator: "/")
    }

    /// The finding the confirmation sheet plans from: one item, one Trash action. Nil when the
    /// item cannot be trashed from Explore at all: outside home, or no inode from the scan.
    public static func finding(for item: Item, home: URL) -> Finding? {
        finding(for: [item], home: home)
    }

    /// One finding for several picked items, so a list can send them to the Trash as one plan
    /// with one Trash action each. Its rule has exactly these paths as roots. A path given
    /// twice counts once. Nil when there is nothing to plan or when any item cannot be trashed
    /// from here at all (outside home, or no inode from the scan): a plan is never quietly
    /// shorter than what the user picked.
    public static func finding(for items: [Item], home: URL) -> Finding? {
        var seen: Set<String> = []
        let unique = items.filter { seen.insert($0.url.comparablePath).inserted }
        guard !unique.isEmpty, unique.allSatisfy({ $0.inode != nil && pattern(for: $0.url, home: home) != nil }),
            let rule = rule(for: unique.map(\.url), home: home), rule.detect.paths?.count == unique.count
        else { return nil }
        return Finding(
            rule: rule, items: unique, bytes: unique.reduce(0) { $0 + $1.bytes },
            lastUsed: unique.compactMap(\.modified).max(), preselected: false)
    }

    /// Why the guard would refuse `url` whatever the user confirms, or nil. Explore asks this
    /// before it offers the sheet, so a protected folder is explained up front instead of
    /// ending in a refused run. It mirrors the guard's denylist by name and decides nothing.
    public static func protectedReason(for url: URL, home: URL) -> String? {
        let homeParts = home.standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > homeParts.count, Array(parts.prefix(homeParts.count)) == homeParts else { return nil }
        let relative = parts.dropFirst(homeParts.count).map { $0.lowercased() }
        let denylist = GuardDenylist.standard
        let split: (String) -> [String] = { $0.lowercased().split(separator: "/").map(String.init) }
        let protected =
            denylist.componentNames.contains { relative.contains($0.lowercased()) }
            || denylist.exact.contains { split($0) == relative }
            || denylist.subtrees.contains {
                let subtree = split($0)
                return relative.starts(with: subtree) || subtree.starts(with: relative)
            }
        return protected
            ? "Fluff never removes protected folders such as Documents, Desktop and Pictures, or anything in them. Use Finder for this item."
            : nil
    }

    /// Why the guard would refuse to move `item` to the Trash right now, or nil when it would
    /// allow it. Lists ask this per file to mark an item as view only. It builds the same rule
    /// and the same action a manual pick gets and hands them to `safetyGuard`, which only
    /// reads (and may ask git whether an enclosing repository tracks the file). Nothing is
    /// planned, logged or changed, and the executor asks the guard again when a plan runs.
    public static func refusal(for item: Item, home: URL, safetyGuard: Guard) -> RefusalReason? {
        guard let finding = finding(for: item, home: home) else {
            return item.inode == nil ? .identityChanged : .outsideHome
        }
        let action = CleanAction(
            ruleID: ruleID, method: .trash, target: .path(item.url, inode: item.inode), estimatedBytes: item.bytes)
        switch safetyGuard.check(action, catalog: [finding.rule]) {
        case .allowed: return nil
        case .refused(let reason, _): return reason
        }
    }

    /// The rule that covers the manual actions of `plan`. Only Trash actions on a path with
    /// this rule id count. Nil when the plan has none.
    public static func rule(covering plan: CleanPlan, home: URL) -> Rule? {
        let urls = plan.actions.compactMap { action -> URL? in
            guard action.ruleID == ruleID, action.method == .trash, case .path(let url, _) = action.target else {
                return nil
            }
            return url
        }
        return rule(for: urls, home: home)
    }

    private static func trimmed(_ path: String) -> String {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// Backslash before every character `fnmatch` treats as special.
    private static func escaped(_ name: String) -> String {
        var result = ""
        for character in name {
            if "*?[]\\".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }
}

/// Runs plans for the app: catalog findings from Clean up and manual picks from Explore.
///
/// Every plan goes to one `Executor`. A plan without manual actions gets the executor on the
/// plain catalog. A plan with manual actions gets an executor whose catalog also holds the one
/// `ManualTrash` rule for exactly those paths. Nothing is removed here.
public struct ManualTrashExecutor: CleanUpRunning {
    let home: URL
    let baseInputs: ExecutorInputsLoader
    let makeExecutor: @Sendable (@escaping ExecutorInputsLoader) -> Executor

    /// - Parameters:
    ///   - home: The home directory that is cleaned.
    ///   - baseInputs: Loads the rule catalog and the ignore list. Nil loads the bundled
    ///     catalog and the ignore list of `home`.
    ///   - makeExecutor: Builds the executor for a run from its inputs loader. Nil builds the
    ///     standard one for `home`.
    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        baseInputs: ExecutorInputsLoader? = nil,
        makeExecutor: (@Sendable (@escaping ExecutorInputsLoader) -> Executor)? = nil
    ) {
        self.home = home
        self.baseInputs = baseInputs ?? { try ExecutorInputs.load(home: home) }
        self.makeExecutor = makeExecutor ?? { ExecutorFactory.executor(home: home, inputs: $0) }
    }

    public func run(
        _ plan: CleanPlan,
        dryRun: Bool,
        onResult: @escaping @Sendable (ActionResult) -> Void
    ) async -> ExecutorReport {
        let base = baseInputs
        guard let manual = ManualTrash.rule(covering: plan, home: home) else {
            return await makeExecutor(base).run(plan, dryRun: dryRun, onResult: onResult)
        }
        let inputs: ExecutorInputsLoader = {
            let loaded = try base()
            // A catalog rule never carries this id. If one does, the guard refuses the action
            // because the id is no longer unique.
            return ExecutorInputs(rules: loaded.rules + [manual], ignoreList: loaded.ignoreList)
        }
        return await makeExecutor(inputs).run(plan, dryRun: dryRun, onResult: onResult)
    }
}
