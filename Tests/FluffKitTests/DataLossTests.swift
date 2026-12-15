import Foundation
import Testing

@testable import FluffKit

/// Rules for the `dataLoss` tests.
enum DataLossFixtures {
    static let text = "Everything in the test volumes is deleted for good."

    /// A valid rule that loses data: review tier, removed by the owner tool, no fallback.
    static func commandRule(dataLoss: String? = text) -> Rule {
        var rule = RuleFixtures.commandRule()
        rule.dataLoss = dataLoss
        return rule
    }

    /// A valid review tier `paths` rule that loses data, removed by the owner tool.
    static func pathsRule(fallback: RemovalMethod? = nil) -> Rule {
        var rule = RuleFixtures.pathsRule(tier: .review)
        rule.remove = Removal(kind: .command, command: ["tool", "clean"], fallback: fallback)
        rule.dataLoss = text
        return rule
    }
}

@Suite struct DataLossTests {
    let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)

    // MARK: model

    @Test func fieldIsAbsentByDefault() throws {
        let rule = RuleFixtures.pathsRule()
        #expect(rule.dataLoss == nil)
        let decoded = try RuleCatalog.decode(Data(try RuleFixtures.json(rule).utf8)).get()
        #expect(decoded.dataLoss == nil)
        #expect(try !RuleFixtures.json(rule).contains("dataLoss"))
    }

    @Test func fieldIsDecodedFromJSON() throws {
        let json = """
            {
              "id": "test.volumes",
              "name": "Test volumes",
              "category": "containers",
              "tier": "review",
              "detect": { "kind": "command", "command": ["tool", "size"] },
              "remove": { "kind": "command", "command": ["tool", "clean"] },
              "why": "Test.",
              "restore": "Not possible.",
              "dataLoss": "\(DataLossFixtures.text)"
            }
            """
        let rule = try RuleCatalog.decode(Data(json.utf8)).get()
        #expect(rule.dataLoss == DataLossFixtures.text)
        #expect(RuleValidator.issues(for: rule).isEmpty)
    }

    @Test func fieldMustBeAString() {
        let json = try! RuleFixtures.json(DataLossFixtures.commandRule())
            .replacingOccurrences(of: "\"dataLoss\":\"\(DataLossFixtures.text)\"", with: "\"dataLoss\":true")
        guard case .failure = RuleCatalog.decode(Data(json.utf8)) else {
            Issue.record("a dataLoss that is not a string must not decode")
            return
        }
    }

    // MARK: validation

    @Test func validRulesWithTheFieldPass() {
        #expect(RuleValidator.issues(for: DataLossFixtures.commandRule()).isEmpty)
        #expect(RuleValidator.issues(for: DataLossFixtures.pathsRule()).isEmpty)
        #expect(RuleValidator.issues(for: DataLossFixtures.pathsRule(fallback: .trash)).isEmpty)
    }

    @Test(arguments: ["", " ", "\n\t"])
    func emptyTextIsRejected(text: String) {
        let issues = RuleValidator.issues(for: DataLossFixtures.commandRule(dataLoss: text))
        #expect(issues == [.emptyField("dataLoss")])
    }

    @Test(arguments: [Tier.safe, Tier.manual])
    func otherTiersAreRejected(tier: Tier) {
        var rule = DataLossFixtures.commandRule()
        rule.tier = tier
        #expect(RuleValidator.issues(for: rule) == [.dataLossNeedsReviewTier])
    }

    @Test func deleteFallbackIsRejected() {
        let issues = RuleValidator.issues(for: DataLossFixtures.pathsRule(fallback: .delete))
        #expect(issues == [.dataLossWithDeleteFallback])
    }

    @Test func constraintsDoNotApplyWithoutTheField() {
        var rule = RuleFixtures.pathsRule(tier: .safe)
        rule.remove = Removal(kind: .command, command: ["tool", "clean"], fallback: .delete)
        #expect(RuleValidator.issues(for: rule).isEmpty)
    }

    @Test func loaderRefusesARuleFileThatBreaksAConstraint() throws {
        var rule = DataLossFixtures.commandRule()
        rule.tier = .safe
        let directory = try RuleFixtures.ruleDirectory(["test.tool.json": try RuleFixtures.json(rule)])
        let error = try #require(throws: RuleCatalogError.self) { try RuleCatalog.load(from: directory) }
        #expect(error.problems.map(\.issue) == [.dataLossNeedsReviewTier])
    }

    // MARK: findings

    @Test func findingExposesTheText() {
        let with = Finding(rule: DataLossFixtures.commandRule(), items: [], bytes: 1, lastUsed: nil, preselected: false)
        #expect(with.dataLoss == DataLossFixtures.text)
        let without = Finding(rule: RuleFixtures.commandRule(), items: [], bytes: 1, lastUsed: nil, preselected: false)
        #expect(without.dataLoss == nil)
    }

    @Test func findingIsNeverPreselected() {
        // Even a caller that asks for it, with a rule the validator would refuse, does not get a selected finding.
        var rule = DataLossFixtures.commandRule()
        rule.tier = .safe
        let finding = Finding(rule: rule, items: [], bytes: 1, lastUsed: nil, preselected: true)
        #expect(finding.preselected == false)

        let harmless = Finding(rule: RuleFixtures.pathsRule(), items: [], bytes: 1, lastUsed: nil, preselected: true)
        #expect(harmless.preselected == true)
    }

    @Test func engineFindingCarriesTheTextAndIsNotPreselected() async throws {
        let rule = DataLossFixtures.commandRule()
        let engine = RuleEngine(
            catalog: try RuleCatalog(rules: [rule]), home: home, sizer: EmptySizer(),
            runner: FakeRunner([["tool", "size"]: .output(CommandOutput(exitCode: 0, stdout: "2GB\n"))]))
        let result = await engine.evaluate(TreeBuilder.tree(TreeBuilder.dir(home, bytes: 0)))
        let finding = try #require(result.findings.first)
        #expect(finding.dataLoss == DataLossFixtures.text)
        #expect(finding.preselected == false)
    }

    // MARK: the real catalog

    /// Fails when a rule file sets `dataLoss` and breaks one of its constraints.
    @Test func catalogRulesWithTheFieldKeepTheConstraints() throws {
        let rules = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory).rules.filter { $0.dataLoss != nil }
        #expect(!rules.isEmpty)
        for rule in rules {
            let text = try #require(rule.dataLoss)
            #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(rule.id)")
            #expect(rule.tier == .review, "\(rule.id)")
            #expect(rule.remove.fallback != .delete, "\(rule.id)")
            #expect(RuleValidator.issues(for: rule).isEmpty, "\(rule.id)")
            let finding = Finding(rule: rule, items: [], bytes: 1, lastUsed: nil, preselected: true)
            #expect(finding.preselected == false, "\(rule.id)")
        }
    }

    /// The rules that lose data. A rule that moves to the Trash is not one of them, see docs/design.md section 7.
    @Test func catalogRulesThatLoseData() throws {
        let catalog = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory)
        let ids = catalog.rules.filter { $0.dataLoss != nil }.map(\.id)
        #expect(ids == ["docker.stopped-containers", "docker.unused-images", "docker.unused-volumes", "git.stale-worktrees", "system.trash", "xcode.unavailable-simulators"])
        for rule in catalog.rules where rule.remove.kind == .trash || rule.remove.fallback == .trash {
            #expect(rule.dataLoss == nil, "\(rule.id) is recoverable from the Trash")
        }
    }
}

@Suite struct FindingVariantTests {
    @Test func findingsOfOneRuleGetDistinctIds() {
        let rule = RuleFixtures.pathsRule(tier: .review)
        let plain = Finding(rule: rule, items: [], bytes: 1, lastUsed: nil, preselected: false)
        let stale = Finding(rule: rule, items: [], bytes: 1, lastUsed: nil, preselected: false, variant: "stale")
        let fresh = Finding(rule: rule, items: [], bytes: 1, lastUsed: nil, preselected: false, variant: "fresh")
        #expect(plain.id == rule.id)
        #expect(Set<String>([plain.id, stale.id, fresh.id]).count == 3)
    }
}
