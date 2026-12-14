import Foundation

/// Loading the catalog failed. Every problem found is listed, not only the first.
public struct RuleCatalogError: Error, Sendable, Equatable, CustomStringConvertible {
    public let problems: [RuleProblem]

    public init(problems: [RuleProblem]) {
        self.problems = problems
    }

    public var description: String {
        "The rule catalog is invalid:\n" + problems.map { "- \($0)" }.joined(separator: "\n")
    }
}

/// The validated set of rules. Either every rule is valid or there is no catalog at all.
public struct RuleCatalog: Sendable, Equatable {
    /// Rules sorted by id.
    public let rules: [Rule]

    /// Validates `rules`. Throws `RuleCatalogError` when any rule is invalid or ids repeat.
    public init(rules: [Rule]) throws {
        var problems: [RuleProblem] = []
        for rule in rules {
            for issue in RuleValidator.issues(for: rule) {
                problems.append(RuleProblem(file: nil, ruleId: rule.id, issue: issue))
            }
        }
        problems += Self.duplicateProblems(rules.map { (file: nil, id: $0.id) })
        guard problems.isEmpty else { throw RuleCatalogError(problems: problems) }
        self.rules = rules.sorted { $0.id < $1.id }
    }

    public func rule(id: String) -> Rule? {
        rules.first { $0.id == id }
    }

    /// Loads the rules bundled with the app.
    public static func bundled() throws -> RuleCatalog {
        guard let directory = RuleCatalogLocation.bundledRulesDirectory else {
            throw RuleCatalogError(problems: [
                RuleProblem(file: nil, ruleId: nil, issue: .unreadableFile(
                    "the rule files were not found next to this program, in ../share/fluff/rules or in an installed Fluff.app"))
            ])
        }
        return try load(from: directory)
    }

    /// Loads every `*.json` file in `directory`, one rule per file named `<id>.json`.
    /// Other files, such as `.gitkeep`, are ignored. Any invalid file fails the whole load.
    public static func load(from directory: URL) throws -> RuleCatalog {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            throw RuleCatalogError(problems: [
                RuleProblem(file: directory.lastPathComponent, ruleId: nil, issue: .unreadableFile(error.localizedDescription))
            ])
        }
        let ruleFiles = names
            .filter { !$0.hasPrefix(".") && ($0 as NSString).pathExtension.lowercased() == "json" }
            .sorted()

        var rules: [Rule] = []
        var problems: [RuleProblem] = []
        var seen: [(file: String?, id: String)] = []
        for file in ruleFiles {
            let url = directory.appendingPathComponent(file)
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                problems.append(RuleProblem(file: file, ruleId: nil, issue: .unreadableFile(error.localizedDescription)))
                continue
            }
            switch decode(data) {
            case .failure(let issues):
                problems += issues.issues.map { RuleProblem(file: file, ruleId: nil, issue: $0) }
            case .success(let rule):
                var issues = RuleValidator.issues(for: rule)
                let expected = rule.id + ".json"
                if file != expected { issues.append(.fileNameMismatch(expected: expected)) }
                problems += issues.map { RuleProblem(file: file, ruleId: rule.id, issue: $0) }
                seen.append((file: file, id: rule.id))
                rules.append(rule)
            }
        }
        problems += duplicateProblems(seen)
        guard problems.isEmpty else { throw RuleCatalogError(problems: problems) }
        return try RuleCatalog(rules: rules)
    }

    /// Decodes one rule file, checking the raw JSON first so typos and wrong types get a clear message.
    public static func decode(_ data: Data) -> Result<Rule, RuleSchemaIssues> {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            return .failure(RuleSchemaIssues([.invalidJSON("the file is not JSON")]))
        }
        guard let root = object as? [String: Any] else {
            return .failure(RuleSchemaIssues([.invalidJSON("the top level must be an object")]))
        }
        let issues = schemaIssues(root)
        guard issues.isEmpty else { return .failure(RuleSchemaIssues(issues)) }
        do {
            return .success(try JSONDecoder().decode(Rule.self, from: data))
        } catch {
            return .failure(RuleSchemaIssues([.invalidJSON(String(describing: error))]))
        }
    }

    /// Issues wrapped so they can travel in a `Result`.
    public struct RuleSchemaIssues: Error, Sendable, Equatable {
        public let issues: [RuleIssue]
        init(_ issues: [RuleIssue]) { self.issues = issues }
    }

    private static let ruleKeys: Set<String> = [
        "id", "name", "category", "tier", "detect", "remove", "why", "restore", "minSize",
        "dataLoss",
    ]
    private static let requiredRuleKeys: [String] = ["id", "name", "category", "tier", "detect", "remove", "why", "restore"]
    private static let detectKeys: Set<String> = [
        "kind", "paths", "names", "markers", "subpaths", "staleDays", "extensions", "minAgeDays", "command", "sizeField", "filter",
        "pathField",
    ]
    private static let removeKeys: Set<String> = ["kind", "command", "fallback"]

    private static func schemaIssues(_ root: [String: Any]) -> [RuleIssue] {
        var issues: [RuleIssue] = []
        for key in root.keys.sorted() where !ruleKeys.contains(key) { issues.append(.unknownKey(key)) }
        for key in requiredRuleKeys where root[key] == nil { issues.append(.missingKey(key)) }

        if let tier = root["tier"] as? String, Tier(rawValue: tier) == nil { issues.append(.unknownTier(tier)) }
        if let category = root["category"] as? String, RuleCategory(rawValue: category) == nil {
            issues.append(.unknownCategory(category))
        }

        if let detect = root["detect"] as? [String: Any] {
            for key in detect.keys.sorted() where !detectKeys.contains(key) { issues.append(.unknownKey("detect.\(key)")) }
            if let kind = detect["kind"] as? String, DetectKind(rawValue: kind) == nil {
                issues.append(.unknownDetectKind(kind))
            }
            if detect["command"] != nil, !isStringArray(detect["command"]) {
                issues.append(.notAnArgumentArray("detect.command"))
            }
            for key in ["paths", "names", "markers", "subpaths", "extensions"] where detect[key] != nil && !isStringArray(detect[key]) {
                issues.append(.notAnArgumentArray("detect.\(key)"))
            }
        }
        if let remove = root["remove"] as? [String: Any] {
            for key in remove.keys.sorted() where !removeKeys.contains(key) { issues.append(.unknownKey("remove.\(key)")) }
            for key in ["kind", "fallback"] {
                if let value = remove[key] as? String, RemovalMethod(rawValue: value) == nil {
                    issues.append(.unknownRemovalMethod(value))
                }
            }
            if remove["command"] != nil, !isStringArray(remove["command"]) {
                issues.append(.notAnArgumentArray("remove.command"))
            }
        }
        return issues
    }

    private static func isStringArray(_ value: Any?) -> Bool {
        guard let array = value as? [Any] else { return false }
        return array.allSatisfy { $0 is String }
    }

    private static func duplicateProblems(_ entries: [(file: String?, id: String)]) -> [RuleProblem] {
        var counts: [String: Int] = [:]
        for entry in entries { counts[entry.id, default: 0] += 1 }
        return entries
            .filter { (counts[$0.id] ?? 0) > 1 }
            .map { RuleProblem(file: $0.file, ruleId: $0.id, issue: .duplicateId($0.id)) }
    }
}
