import Foundation
import Testing

@testable import FluffKit

@Suite struct RuleCatalogTests {
    // MARK: the real catalog

    @Test func everyRuleFileInTheRepoIsValid() throws {
        let catalog = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory)
        #expect(!catalog.rules.isEmpty)
    }

    @Test func bundledCatalogLoadsAndMatchesTheRepo() throws {
        let bundled = try RuleCatalog.bundled()
        let repo = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory)
        #expect(bundled == repo)
        for id in ["go.build-cache", "homebrew.cache", "docker.build-cache"] {
            #expect(bundled.rule(id: id) != nil)
        }
    }

    // MARK: loading

    @Test func loaderIgnoresNonJSONFiles() throws {
        let rule = RuleFixtures.pathsRule()
        let directory = try RuleFixtures.ruleDirectory([
            "test.cache.json": try RuleFixtures.json(rule),
            ".gitkeep": "",
            "README.md": "not a rule",
            ".hidden.json": "{ broken",
        ])
        let catalog = try RuleCatalog.load(from: directory)
        #expect(catalog.rules == [rule])
    }

    @Test func emptyDirectoryGivesEmptyCatalog() throws {
        let directory = try RuleFixtures.ruleDirectory([".gitkeep": ""])
        #expect(try RuleCatalog.load(from: directory).rules.isEmpty)
    }

    @Test func oneBadFileFailsTheWholeLoad() throws {
        let directory = try RuleFixtures.ruleDirectory([
            "test.cache.json": try RuleFixtures.json(RuleFixtures.pathsRule()),
            "test.broken.json": "{ not json",
        ])
        let error = try #require(throws: RuleCatalogError.self) { try RuleCatalog.load(from: directory) }
        #expect(error.problems.map(\.file) == ["test.broken.json"])
    }

    @Test func missingDirectoryFails() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("fluff-missing-\(UUID().uuidString)")
        #expect(throws: RuleCatalogError.self) { try RuleCatalog.load(from: missing) }
    }

    @Test func fileNameMustMatchId() throws {
        let directory = try RuleFixtures.ruleDirectory(["other.name.json": try RuleFixtures.json(RuleFixtures.pathsRule())])
        try expectLoadIssue(in: directory, .fileNameMismatch(expected: "test.cache.json"))
    }

    @Test func duplicateIdsAreRejected() throws {
        let rule = RuleFixtures.pathsRule()
        let error = try #require(throws: RuleCatalogError.self) { try RuleCatalog(rules: [rule, rule]) }
        #expect(error.problems.contains { $0.issue == .duplicateId("test.cache") })
    }

    // MARK: schema problems caught in the raw JSON

    static let validJSON = """
        {
          "id": "test.cache",
          "name": "Test cache",
          "category": "apps",
          "tier": "safe",
          "detect": { "kind": "paths", "paths": ["~/Library/Caches/test"] },
          "remove": { "kind": "delete" },
          "why": "Test.",
          "restore": "Test."
        }
        """

    @Test func validJSONLoads() throws {
        let directory = try RuleFixtures.ruleDirectory(["test.cache.json": Self.validJSON])
        #expect(try RuleCatalog.load(from: directory).rules.count == 1)
    }

    @Test(arguments: [
        ("\"tier\": \"safe\"", "\"tier\": \"maybe\"", RuleIssue.unknownTier("maybe")),
        ("\"category\": \"apps\"", "\"category\": \"games\"", RuleIssue.unknownCategory("games")),
        ("\"kind\": \"paths\"", "\"kind\": \"magic\"", RuleIssue.unknownDetectKind("magic")),
        ("\"kind\": \"delete\"", "\"kind\": \"shred\"", RuleIssue.unknownRemovalMethod("shred")),
        ("\"why\": \"Test.\",", "\"why\": \"Test.\", \"minsize\": \"1GB\",", RuleIssue.unknownKey("minsize")),
        ("\"name\": \"Test cache\",", "", RuleIssue.missingKey("name")),
        (
            "\"remove\": { \"kind\": \"delete\" }",
            "\"remove\": { \"kind\": \"command\", \"command\": \"go clean -cache\" }",
            RuleIssue.notAnArgumentArray("remove.command")
        ),
        (
            "\"detect\": { \"kind\": \"paths\", \"paths\": [\"~/Library/Caches/test\"] }",
            "\"detect\": { \"kind\": \"command\", \"command\": \"docker system df\" }",
            RuleIssue.notAnArgumentArray("detect.command")
        ),
    ])
    func schemaProblemsAreRejected(original: String, replacement: String, expected: RuleIssue) throws {
        let text = Self.validJSON.replacingOccurrences(of: original, with: replacement)
        #expect(text != Self.validJSON)
        let directory = try RuleFixtures.ruleDirectory(["test.cache.json": text])
        try expectLoadIssue(in: directory, expected)
    }

    private func expectLoadIssue(in directory: URL, _ expected: RuleIssue) throws {
        let error = try #require(throws: RuleCatalogError.self) { try RuleCatalog.load(from: directory) }
        #expect(error.problems.contains { $0.issue == expected }, "got \(error.problems)")
    }
}
