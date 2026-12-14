import Foundation
import Testing

@testable import FluffKit

/// Fixture tests for the bundled rules: one match and one non-match each.
@Suite struct ExampleRuleTests {
    let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)

    private func rule(_ id: String) throws -> Rule {
        try #require(try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory).rule(id: id))
    }

    private func findings(_ rule: Rule, tree: SizeTree, runner: FakeRunner = FakeRunner([:])) async throws -> RuleEvaluation {
        let engine = RuleEngine(catalog: try RuleCatalog(rules: [rule]), home: home, sizer: EmptySizer(), runner: runner)
        return await engine.evaluate(tree)
    }

    private func minSize(_ rule: Rule) throws -> Int64 {
        try #require(rule.minSize.flatMap(ByteSize.parse))
    }

    // MARK: go.build-cache

    @Test func goBuildCacheMatches() async throws {
        let rule = try rule("go.build-cache")
        let size = try minSize(rule) * 2
        let tree = TreeBuilder.tree(home: home, sizes: ["Library/Caches/go-build": size, "go/pkg/mod": size])
        let finding = try #require(try await findings(rule, tree: tree).findings.first)
        #expect(finding.bytes == size)
        #expect(finding.items.map(\.url.path) == ["/Users/example/Library/Caches/go-build"])
        #expect(finding.preselected)
    }

    @Test func goBuildCacheDoesNotMatchElsewhereOrWhenSmall() async throws {
        let rule = try rule("go.build-cache")
        let size = try minSize(rule)
        let elsewhere = TreeBuilder.tree(home: home, sizes: ["Library/Caches/go-build-other": size * 2, "go/pkg/mod": size * 2])
        #expect(try await findings(rule, tree: elsewhere).findings.isEmpty)
        let small = TreeBuilder.tree(home: home, sizes: ["Library/Caches/go-build": size - 1])
        #expect(try await findings(rule, tree: small).findings.isEmpty)
    }

    @Test func goBuildCacheOnDisk() async throws {
        var rule = try rule("go.build-cache")
        rule.minSize = nil
        let home = try RuleFixtures.makeTempHome()
        try RuleFixtures.writeFile("Library/Caches/go-build/ab/abcdef-d", bytes: 8192, in: home)
        let engine = RuleEngine(
            catalog: try RuleCatalog(rules: [rule]), home: home, sizer: FileSystemPathSizer(), runner: FakeRunner([:]))
        let tree = TreeBuilder.tree(TreeBuilder.dir(home.appendingPathComponent("unrelated"), bytes: 0))
        #expect(try await engine.findings(in: tree).first?.bytes ?? 0 >= 8192)
    }

    // MARK: homebrew.cache

    @Test func homebrewCacheMatches() async throws {
        let rule = try rule("homebrew.cache")
        let size = try minSize(rule) + 1
        let tree = TreeBuilder.tree(home: home, sizes: ["Library/Caches/Homebrew/downloads": size])
        let finding = try #require(try await findings(rule, tree: tree).findings.first)
        #expect(finding.bytes == size)
        #expect(finding.items.map(\.url.lastPathComponent) == ["Homebrew"])
    }

    @Test func homebrewCacheDoesNotMatchOtherCaches() async throws {
        let rule = try rule("homebrew.cache")
        let size = try minSize(rule) * 10
        let tree = TreeBuilder.tree(home: home, sizes: ["Library/Caches/HomebrewOther": size, "Library/Logs/Homebrew": size])
        #expect(try await findings(rule, tree: tree).findings.isEmpty)
    }

    // MARK: docker.build-cache

    static let dockerCommand = ["docker", "system", "df", "--format", "json"]

    private func docker(_ stdout: String) -> FakeRunner {
        FakeRunner([Self.dockerCommand: .output(CommandOutput(exitCode: 0, stdout: stdout))])
    }

    @Test func dockerBuildCacheMatches() async throws {
        let rule = try rule("docker.build-cache")
        let result = try await findings(rule, tree: TreeBuilder.tree(home: home, sizes: [:]), runner: docker(CommandMatcherTests.dockerOutput))
        let finding = try #require(result.findings.first)
        #expect(finding.bytes == 3_972_000_000)
        #expect(finding.items.isEmpty)
        #expect(!finding.preselected)
    }

    @Test func dockerBuildCacheDoesNotMatchWhenEmpty() async throws {
        let rule = try rule("docker.build-cache")
        let output = """
            {"Active":"1","Reclaimable":"20GB (90%)","Size":"22GB","TotalCount":"5","Type":"Images"}
            {"Active":"0","Reclaimable":"0B","Size":"0B","TotalCount":"0","Type":"Build Cache"}
            """
        let result = try await findings(rule, tree: TreeBuilder.tree(home: home, sizes: [:]), runner: docker(output))
        #expect(result.findings.isEmpty)
        #expect(result.unavailable.isEmpty)
    }

    @Test func dockerBuildCacheIsUnavailableWithoutDocker() async throws {
        let rule = try rule("docker.build-cache")
        let missing = FakeRunner([Self.dockerCommand: .error(.toolNotFound("docker"))])
        let result = try await findings(rule, tree: TreeBuilder.tree(home: home, sizes: [:]), runner: missing)
        #expect(result.unavailable == [UnavailableRule(rule: rule, reason: .toolMissing("docker"))])

        let daemonDown = FakeRunner([Self.dockerCommand: .output(CommandOutput(exitCode: 1, stdout: ""))])
        let down = try await findings(rule, tree: TreeBuilder.tree(home: home, sizes: [:]), runner: daemonDown)
        #expect(down.unavailable.first?.reason == .commandFailed(exitCode: 1))
    }
}
