import Foundation

/// Reads and extends `ignore.json`.
///
/// Entries are only ever added here. A file that exists but cannot be read is never
/// overwritten, so a damaged list is not silently replaced by a shorter one.
public struct IgnoreListStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The store for `~/Library/Application Support/Fluff/ignore.json` of `home`.
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.init(fileURL: IgnoreList.defaultLocation(home: home))
    }

    /// The current list. A missing file is an empty list.
    public func load() throws -> IgnoreList {
        try IgnoreList.load(from: fileURL)
    }

    /// Adds a rule id and saves the list. Does nothing when the id is already there.
    /// Throws when the current file cannot be read or the new one cannot be written.
    @discardableResult
    public func addRule(_ ruleID: String) throws -> IgnoreList {
        var list = try load()
        guard !list.rules.contains(ruleID) else { return list }
        list.rules.append(ruleID)
        try save(list)
        return list
    }

    private func save(_ list: IgnoreList) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(list).write(to: fileURL, options: .atomic)
    }
}

/// The rule engine on the bundled catalog, with `ignore.json` read again for every pass, so a
/// rule the user just ignored is gone from the next scan.
///
/// Throws when the catalog or the ignore list cannot be loaded. No findings are better than
/// findings that disregard what the user asked never to see.
public struct BundledRuleMatcher: RuleMatching {
    public let home: URL
    let loadCatalog: @Sendable () throws -> RuleCatalog
    let ignoreStore: IgnoreListStore

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.init(home: home, ignoreStore: IgnoreListStore(home: home), catalog: { try RuleCatalog.bundled() })
    }

    public init(home: URL, ignoreStore: IgnoreListStore, catalog: @escaping @Sendable () throws -> RuleCatalog) {
        self.home = home
        self.ignoreStore = ignoreStore
        self.loadCatalog = catalog
    }

    public func findings(in tree: SizeTree) async throws -> [Finding] {
        let engine = RuleEngine(catalog: try loadCatalog(), ignore: try ignoreStore.load(), home: home)
        return try await engine.findings(in: tree)
    }

    public func evaluate(_ tree: SizeTree) async throws -> RuleEvaluation {
        let engine = RuleEngine(catalog: try loadCatalog(), ignore: try ignoreStore.load(), home: home)
        return await engine.evaluate(tree)
    }
}
