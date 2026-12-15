import Foundation

/// Why a rule could not be evaluated on this machine.
public enum UnavailableReason: Sendable, Equatable {
    /// The tool the rule asks is not installed.
    case toolMissing(String)
    /// The tool ran but exited with a non-zero status, for example Docker without a running daemon.
    case commandFailed(exitCode: Int32)
    /// The tool could not be started or did not finish in time.
    case launchFailed(String)
    /// The tool's output held no size.
    case unparsableOutput

    /// The reason as the end of a sentence that starts with the rule's name.
    public var text: String {
        switch self {
        case .toolMissing(let tool): "\(tool) is not installed"
        case .commandFailed(let exitCode): "its command exited with code \(exitCode)"
        case .launchFailed(let detail): "its command could not run: \(detail)"
        case .unparsableOutput: "its command printed no size"
        }
    }
}

/// A rule that produced no answer, as opposed to one that matched nothing.
public struct UnavailableRule: Sendable, Equatable {
    public let rule: Rule
    public let reason: UnavailableReason

    public init(rule: Rule, reason: UnavailableReason) {
        self.rule = rule
        self.reason = reason
    }
}

/// Everything one pass of the rule engine learned.
public struct RuleEvaluation: Sendable, Equatable {
    public let findings: [Finding]
    public let unavailable: [UnavailableRule]

    public init(findings: [Finding], unavailable: [UnavailableRule]) {
        self.findings = findings
        self.unavailable = unavailable
    }
}

/// Applies the catalog to a scan result. Handles `paths`, `command` and `orphan` rules itself and hands
/// `artifact`, `git-worktree` and `downloads` rules to their matchers, with ages measured against the scan time.
///
/// Sizes come from the scan tree. Paths the tree does not hold are sized through `sizer`.
/// Nothing on disk is changed, and commands only report sizes.
public struct RuleEngine: RuleMatching {
    public let catalog: RuleCatalog
    public let ignore: IgnoreList
    public let home: URL
    public let sizer: any PathSizing
    public let runner: any CommandRunning
    /// Where the orphan matcher learns what is installed and running. Nil reads this machine.
    public var orphanSources: OrphanSources?

    /// Seconds a detect command may run before it is stopped.
    public static let commandTimeout: TimeInterval = 60

    public init(
        catalog: RuleCatalog,
        ignore: IgnoreList = .empty,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        sizer: any PathSizing = FileSystemPathSizer(),
        runner: any CommandRunning = ProcessCommandRunner()
    ) {
        self.catalog = catalog
        self.ignore = ignore
        self.home = home
        self.sizer = sizer
        self.runner = runner
    }

    public func findings(in tree: SizeTree) async throws -> [Finding] {
        await evaluate(tree).findings
    }

    /// Findings plus the rules that could not be evaluated.
    public func evaluate(_ tree: SizeTree) async -> RuleEvaluation {
        var findings: [Finding] = []
        var unavailable: [UnavailableRule] = []
        for rule in catalog.rules where !ignore.ignores(ruleId: rule.id) {
            switch rule.detect.kind {
            case .paths:
                if let finding = await pathsFinding(rule, tree: tree) { findings.append(finding) }
            case .command:
                switch await commandFinding(rule, tree: tree) {
                case .found(let finding): findings.append(finding)
                case .nothing: break
                case .unavailable(let reason): unavailable.append(UnavailableRule(rule: rule, reason: reason))
                }
            case .artifact:
                findings += artifactMatcher.findings(for: rule, among: catalog.rules, in: tree, now: tree.scannedAt)
            case .gitWorktree:
                findings += gitWorktreeMatcher.findings(for: rule, among: catalog.rules, in: tree, now: tree.scannedAt)
            case .downloads:
                if let finding = await downloadsMatcher.finding(for: rule, in: tree, now: tree.scannedAt) { findings.append(finding) }
            case .orphan:
                let orphans = OrphanMatcher(home: home, ignore: ignore, sizer: sizer, runner: runner, sources: orphanSources)
                if let finding = await orphans.finding(for: rule, tree: tree) { findings.append(finding) }
            }
        }
        return RuleEvaluation(findings: findings, unavailable: unavailable)
    }

    // MARK: paths

    func pathsFinding(_ rule: Rule, tree: SizeTree) async -> Finding? {
        var items: [Item] = []
        for text in rule.detect.paths ?? [] {
            guard let pattern = PathPattern(text) else { continue }
            for url in await expand(pattern, tree: tree)
            where !ignore.ignores(url, home: home) && !ProtectedPaths.isOwnData(url, home: home) {
                if let item = await item(at: url, tree: tree) { items.append(item) }
            }
        }
        items = Self.outermost(items)
        return makeFinding(rule, items: items, bytes: items.reduce(0) { $0 + $1.bytes })
    }

    /// Concrete locations for `pattern`, using names from the tree and from disk.
    func expand(_ pattern: PathPattern, tree: SizeTree) async -> [URL] {
        var current = [home]
        for component in pattern.components {
            var next: [URL] = []
            for directory in current {
                guard PathPattern.isGlob(component) else {
                    next.append(directory.appendingPathComponent(component))
                    continue
                }
                var names = Set(tree.node(at: directory)?.children.map(\.url.lastPathComponent) ?? [])
                names.formUnion(await sizer.childNames(of: directory))
                for name in names.sorted() where PathPattern.matches(component, name) {
                    next.append(directory.appendingPathComponent(name))
                }
            }
            current = next
        }
        return current
    }

    private func item(at url: URL, tree: SizeTree) async -> Item? {
        if let node = tree.node(at: url) {
            return Item(url: node.url, bytes: node.bytes, inode: node.inode, modified: node.modified)
        }
        return await sizer.item(at: url)
    }

    /// Drops items that lie inside another item, so nothing is counted twice.
    static func outermost(_ items: [Item]) -> [Item] {
        var kept: [Item] = []
        for item in items.sorted(by: { $0.url.comparablePath.count < $1.url.comparablePath.count })
        where !kept.contains(where: { item.url.isSameOrInside($0.url) }) {
            kept.append(item)
        }
        return kept.sorted { $0.bytes > $1.bytes }
    }

    // MARK: command

    enum CommandOutcome {
        case found(Finding)
        case nothing
        case unavailable(UnavailableReason)
    }

    func commandFinding(_ rule: Rule, tree: SizeTree) async -> CommandOutcome {
        guard let command = rule.detect.command, let tool = command.first else {
            return .unavailable(.launchFailed("no command"))
        }
        let output: CommandOutput
        do {
            output = try await runner.runInBackground(
                Command(.tool(tool), arguments: Array(command.dropFirst()), timeout: Self.commandTimeout))
        } catch CommandRunnerError.toolNotFound {
            return .unavailable(.toolMissing(tool))
        } catch CommandRunnerError.launchFailed(let reason) {
            return .unavailable(.launchFailed(reason))
        } catch CommandRunnerError.timedOut {
            return .unavailable(.launchFailed("timed out"))
        } catch {
            return .unavailable(.launchFailed(String(describing: error)))
        }
        guard output.exitCode == 0 else { return .unavailable(.commandFailed(exitCode: output.exitCode)) }
        let bytes: Int64
        if let pathField = rule.detect.pathField {
            guard let paths = CommandSizeParser.paths(in: output.stdout, field: pathField) else {
                return .unavailable(.unparsableOutput)
            }
            // The tool removes these, not Fluff, so they are only measured. Anything
            // outside home or on the ignore list is left out of the size.
            var listed: [Item] = []
            for path in Set(paths) where path.hasPrefix("/") {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                guard url.isSameOrInside(home), url.comparablePath != home.comparablePath, !ignore.ignores(url, home: home) else {
                    continue
                }
                if let item = await item(at: url, tree: tree) { listed.append(item) }
            }
            bytes = Self.outermost(listed).reduce(0) { $0 + $1.bytes }
        } else {
            guard let parsed = CommandSizeParser.size(in: output.stdout, field: rule.detect.sizeField, filter: rule.detect.filter)
            else { return .unavailable(.unparsableOutput) }
            bytes = parsed
        }
        guard let finding = makeFinding(rule, items: [], bytes: bytes) else { return .nothing }
        return .found(finding)
    }

    // MARK: shared

    private func makeFinding(_ rule: Rule, items: [Item], bytes: Int64) -> Finding? {
        guard bytes > 0 else { return nil }
        if let minSize = rule.minSize.flatMap(ByteSize.parse), bytes < minSize { return nil }
        let lastUsed = items.compactMap(\.modified).max()
        return Finding(rule: rule, items: items, bytes: bytes, lastUsed: lastUsed, preselected: rule.tier == .safe)
    }
}

extension SizeTree {
    /// The node at `url`, or nil when the tree does not hold it.
    func node(at url: URL) -> SizeNode? {
        let rootPath = root.url.comparablePath
        let target = url.comparablePath
        if target == rootPath { return root }
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        guard target.hasPrefix(prefix) else { return nil }
        var node = root
        for component in target.dropFirst(prefix.count).split(separator: "/") {
            guard let child = node.children.first(where: { $0.url.lastPathComponent == component }) else { return nil }
            node = child
        }
        return node
    }
}
