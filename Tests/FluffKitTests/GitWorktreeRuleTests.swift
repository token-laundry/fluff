import Foundation
import Testing

@testable import FluffKit

/// Validation of `git-worktree` rules: the kind is accepted in one complete shape only.
@Suite struct GitWorktreeRuleTests {
    private func rule(_ change: (inout Rule) -> Void) -> Rule {
        var rule = WorktreeFixture.rule
        change(&rule)
        return rule
    }

    @Test func theCompleteShapeIsValidAndDecodesFromJSON() throws {
        #expect(RuleValidator.issues(for: WorktreeFixture.rule).isEmpty)
        let json = """
            {
              "id": "test.worktrees",
              "name": "Test worktrees",
              "category": "languages",
              "tier": "review",
              "detect": { "kind": "git-worktree", "staleDays": 30 },
              "remove": { "kind": "git-worktree" },
              "why": "Test.",
              "restore": "Test.",
              "dataLoss": "Ignored files are deleted for good."
            }
            """
        #expect(try RuleCatalog.decode(Data(json.utf8)).get() == WorktreeFixture.rule)
        #expect(RuleValidator.issues(for: rule { $0.detect.staleDays = nil }).isEmpty)
    }

    @Test func theKindCannotBeCombinedWithAnotherRemoval() {
        for kind in [RemovalMethod.delete, .trash] {
            #expect(RuleValidator.issues(for: rule { $0.remove = Removal(kind: kind) }).contains(.gitWorktreeNeedsOwnRemoval), "\(kind)")
        }
        let byCommand = rule { $0.remove = Removal(kind: .command, command: ["git", "worktree", "prune"]) }
        #expect(RuleValidator.issues(for: byCommand).contains(.gitWorktreeNeedsOwnRemoval))
        // No fallback and no argument list of its own.
        #expect(RuleValidator.issues(for: rule { $0.remove.fallback = .delete }).contains(.invalidFallback))
        #expect(RuleValidator.issues(for: rule { $0.remove.fallback = .trash }).contains(.invalidFallback))
        #expect(RuleValidator.issues(for: rule { $0.remove.command = ["git", "worktree", "remove", "--force"] }).contains(.removalCommandNotAllowed))
    }

    @Test func theRemovalIsOnlyForItsOwnDetectKind() {
        let paths = Rule(
            id: "test.paths", name: "Test", category: .languages, tier: .review,
            detect: Detect(kind: .paths, paths: ["~/work/app-feature"]), remove: Removal(kind: .gitWorktree),
            why: "Test.", restore: "Test.", dataLoss: "Test.")
        #expect(RuleValidator.issues(for: paths) == [.gitWorktreeRemovalNeedsOwnDetect])
        let artifact = Rule(
            id: "test.artifact", name: "Test", category: .languages, tier: .review,
            detect: Detect(kind: .artifact, names: ["node_modules"], markers: ["package.json"]), remove: Removal(kind: .gitWorktree),
            why: "Test.", restore: "Test.", dataLoss: "Test.")
        #expect(RuleValidator.issues(for: artifact) == [.gitWorktreeRemovalNeedsOwnDetect])
        // Not as the fallback of a command either.
        var fallback = RuleFixtures.pathsRule(tier: .review)
        fallback.remove = Removal(kind: .command, command: ["tool", "clean"], fallback: .gitWorktree)
        #expect(RuleValidator.issues(for: fallback) == [.invalidFallback])
    }

    @Test func tierAndDataLossAreRequired() {
        #expect(RuleValidator.issues(for: rule { $0.dataLoss = nil }) == [.gitWorktreeNeedsDataLoss])
        #expect(RuleValidator.issues(for: rule { $0.dataLoss = " " }) == [.emptyField("dataLoss")])
        // A Safe or Manual tier is refused twice over: by the kind and by `dataLoss`.
        for tier in [Tier.safe, .manual] {
            let issues = RuleValidator.issues(for: rule { $0.tier = tier })
            #expect(issues.contains(.gitWorktreeNeedsReviewTier), "\(tier)")
            #expect(issues.contains(.dataLossNeedsReviewTier), "\(tier)")
            #expect(RuleValidator.issues(for: rule { $0.tier = tier; $0.dataLoss = nil }).contains(.gitWorktreeNeedsReviewTier), "\(tier)")
        }
    }

    @Test func noOtherDetectFieldIsAccepted() {
        #expect(RuleValidator.issues(for: rule { $0.detect.staleDays = 0 }) == [.invalidStaleDays])
        let changes: [(String, (inout Rule) -> Void)] = [
            ("detect.paths", { $0.detect.paths = ["~/work"] }),
            ("detect.names", { $0.detect.names = ["worktrees"] }),
            ("detect.markers", { $0.detect.markers = ["package.json"] }),
            ("detect.subpaths", { $0.detect.subpaths = ["src"] }),
            ("detect.extensions", { $0.detect.extensions = ["dmg"] }),
            ("detect.minAgeDays", { $0.detect.minAgeDays = 3 }),
            ("detect.command", { $0.detect.command = ["git", "worktree", "list"] }),
            ("detect.sizeField", { $0.detect.sizeField = "Size" }),
            ("detect.filter", { $0.detect.filter = ["a": "b"] }),
            ("detect.pathField", { $0.detect.pathField = "path" }),
        ]
        for (key, change) in changes {
            #expect(RuleValidator.issues(for: rule(change)) == [.gitWorktreeFieldNotAllowed(key)], "\(key)")
        }
    }

    @Test func aCatalogWithAnUnsafeWorktreeRuleDoesNotLoad() throws {
        let unsafe = rule { $0.remove.fallback = .delete }
        let directory = try RuleFixtures.ruleDirectory(["test.worktrees.json": try RuleFixtures.json(unsafe)])
        #expect(throws: (any Error).self) { try RuleCatalog.load(from: directory) }
        let valid = try RuleFixtures.ruleDirectory(["test.worktrees.json": try RuleFixtures.json(WorktreeFixture.rule)])
        #expect(try RuleCatalog.load(from: valid).rules == [WorktreeFixture.rule])
    }

    @Test func theBundledCatalogHoldsOneWorktreeRule() throws {
        let catalog = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory)
        #expect(catalog.rules.filter { $0.detect.kind == .gitWorktree || $0.remove.kind == .gitWorktree }.map(\.id) == ["git.stale-worktrees"])
    }
}
