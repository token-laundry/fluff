import Foundation
import Testing

@testable import FluffKit

@Suite struct ScaffoldTests {
    @Test func versionMatchesVersionFile() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let text = try String(contentsOf: repoRoot.appendingPathComponent("version.txt"), encoding: .utf8)
        #expect(text.trimmingCharacters(in: .whitespacesAndNewlines) == FluffVersion.current)
    }

    @Test func designExampleRuleDecodes() throws {
        let json = """
            {
              "id": "go.build-cache",
              "name": "Go build cache",
              "category": "languages",
              "tier": "safe",
              "detect": { "kind": "paths", "paths": ["~/Library/Caches/go-build"] },
              "remove": { "kind": "command", "command": ["go", "clean", "-cache"], "fallback": "delete" },
              "why": "Compiled package cache. Go rebuilds it on the next build.",
              "restore": "Automatic. First build after cleanup is slower.",
              "minSize": "500MB"
            }
            """
        let rule = try JSONDecoder().decode(Rule.self, from: Data(json.utf8))
        #expect(rule.id == "go.build-cache")
        #expect(rule.category == .languages)
        #expect(rule.tier == .safe)
        #expect(rule.detect.kind == .paths)
        #expect(rule.remove.kind == .command)
        #expect(rule.remove.fallback == .delete)

        let roundTrip = try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule))
        #expect(roundTrip == rule)
    }

    @Test func rulesResourceDirectoryIsBundled() {
        #expect(RuleCatalogLocation.bundledRulesDirectory != nil)
    }
}
