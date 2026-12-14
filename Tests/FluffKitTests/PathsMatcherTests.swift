import Foundation
import Testing

@testable import FluffKit

@Suite struct PathsMatcherTests {
    let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)

    private func engine(_ rules: [Rule], ignore: IgnoreList = .empty, home: URL? = nil, sizer: any PathSizing = EmptySizer())
        throws -> RuleEngine
    {
        RuleEngine(
            catalog: try RuleCatalog(rules: rules), ignore: ignore, home: home ?? self.home, sizer: sizer,
            runner: FakeRunner([:]))
    }

    @Test func literalPathIsSizedFromTheTree() async throws {
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let tree = TreeBuilder.tree(home: home, sizes: ["Library/Caches/test": 4_000, "Library/Caches/other": 9_000], modified: modified)
        let findings = try await engine([RuleFixtures.pathsRule()]).findings(in: tree)

        let finding = try #require(findings.first)
        #expect(findings.count == 1)
        #expect(finding.bytes == 4_000)
        #expect(finding.items.map(\.url.path) == ["/Users/example/Library/Caches/test"])
        #expect(finding.lastUsed == modified)
        #expect(finding.preselected)
    }

    @Test func missingPathGivesNoFinding() async throws {
        let tree = TreeBuilder.tree(home: home, sizes: ["Library/Caches/other": 9_000])
        #expect(try await engine([RuleFixtures.pathsRule()]).findings(in: tree).isEmpty)
    }

    @Test func reviewTierIsNotPreselected() async throws {
        let tree = TreeBuilder.tree(home: home, sizes: ["Library/Caches/test": 4_000])
        let findings = try await engine([RuleFixtures.pathsRule(tier: .review)]).findings(in: tree)
        #expect(findings.first?.preselected == false)
    }

    @Test func globsMatchPerComponent() async throws {
        let tree = TreeBuilder.tree(
            home: home,
            sizes: [
                "Library/Caches/com.a.ShipIt": 100,
                "Library/Caches/com.b.ShipIt": 200,
                "Library/Caches/com.c.Other": 400,
                "Library/Caches/.hidden.ShipIt": 800,
            ])
        let rule = RuleFixtures.pathsRule(paths: ["~/Library/Caches/*.ShipIt"])
        let finding = try #require(try await engine([rule]).findings(in: tree).first)
        #expect(finding.bytes == 300)
        #expect(Set(finding.items.map(\.url.lastPathComponent)) == ["com.a.ShipIt", "com.b.ShipIt"])
    }

    @Test func globsInTheMiddleOfAPath() async throws {
        let tree = TreeBuilder.tree(
            home: home,
            sizes: [
                "Library/Application Support/JetBrains/IntelliJ2024.1/cache": 10,
                "Library/Application Support/JetBrains/GoLand2024.2/cache": 20,
                "Library/Application Support/JetBrains/GoLand2024.2/options": 40,
            ])
        let rule = RuleFixtures.pathsRule(paths: ["~/Library/Application Support/JetBrains/*/cache"])
        let finding = try #require(try await engine([rule]).findings(in: tree).first)
        #expect(finding.bytes == 30)
        #expect(finding.items.count == 2)
    }

    @Test func overlappingPatternsCountOnce() async throws {
        let tree = TreeBuilder.tree(home: home, sizes: ["Library/Caches/test/a": 100, "Library/Caches/test/b": 50])
        let rule = RuleFixtures.pathsRule(paths: ["~/Library/Caches/test", "~/Library/Caches/test/*", "~/Library/Caches/test"])
        let finding = try #require(try await engine([rule]).findings(in: tree).first)
        #expect(finding.bytes == 150)
        #expect(finding.items.map(\.url.lastPathComponent) == ["test"])
    }

    @Test func minSizeHidesSmallFindings() async throws {
        let tree = TreeBuilder.tree(home: home, sizes: ["Library/Caches/test": 999_999])
        #expect(try await engine([RuleFixtures.pathsRule(minSize: "1MB")]).findings(in: tree).isEmpty)

        let bigger = TreeBuilder.tree(home: home, sizes: ["Library/Caches/test": 1_000_000])
        #expect(try await engine([RuleFixtures.pathsRule(minSize: "1MB")]).findings(in: bigger).count == 1)
    }

    @Test func treeRootedAboveHomeWorks() async throws {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let cache = TreeBuilder.dir(home.appendingPathComponent("Library/Caches/test"), bytes: 77)
        let tree = TreeBuilder.tree(
            TreeBuilder.dir(root, bytes: 77, [
                TreeBuilder.dir(URL(fileURLWithPath: "/Users"), bytes: 77, [
                    TreeBuilder.dir(home, bytes: 77, [
                        TreeBuilder.dir(home.appendingPathComponent("Library"), bytes: 77, [
                            TreeBuilder.dir(home.appendingPathComponent("Library/Caches"), bytes: 77, [cache])
                        ])
                    ])
                ])
            ]))
        let finding = try #require(try await engine([RuleFixtures.pathsRule()]).findings(in: tree).first)
        #expect(finding.bytes == 77)
    }

    @Test func pathsOutsideTheTreeUseTheSizer() async throws {
        let home = try RuleFixtures.makeTempHome()
        try RuleFixtures.writeFile("Library/Caches/test/a.bin", bytes: 64 * 1024, in: home)
        try RuleFixtures.writeFile("Library/Caches/test/sub/b.bin", bytes: 32 * 1024, in: home)
        // A quick scan of some other root: the rule path is not in the tree.
        let tree = TreeBuilder.tree(TreeBuilder.dir(home.appendingPathComponent("elsewhere"), bytes: 0))

        let finding = try #require(
            try await engine([RuleFixtures.pathsRule()], home: home, sizer: FileSystemPathSizer()).findings(in: tree).first)
        #expect(finding.bytes >= 96 * 1024)
        #expect(finding.items.first?.inode != nil)
    }

    @Test func globsExpandAgainstDiskWhenTheTreeLacksThem() async throws {
        let home = try RuleFixtures.makeTempHome()
        try RuleFixtures.writeFile("Library/Caches/one.ShipIt/x", bytes: 4096, in: home)
        try RuleFixtures.writeFile("Library/Caches/two.ShipIt/x", bytes: 4096, in: home)
        try RuleFixtures.writeFile("Library/Caches/keep/x", bytes: 4096, in: home)
        let tree = TreeBuilder.tree(TreeBuilder.dir(home, bytes: 0))
        let rule = RuleFixtures.pathsRule(paths: ["~/Library/Caches/*.ShipIt"])
        let finding = try #require(
            try await engine([rule], home: home, sizer: FileSystemPathSizer()).findings(in: tree).first)
        #expect(Set(finding.items.map(\.url.lastPathComponent)) == ["one.ShipIt", "two.ShipIt"])
    }

    @Test func symlinkedRulePathsAreNotFollowed() async throws {
        let home = try RuleFixtures.makeTempHome()
        let target = try RuleFixtures.writeFile("Documents/big.bin", bytes: 256 * 1024, in: home)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Caches"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: home.appendingPathComponent("Library/Caches/test"), withDestinationURL: target.deletingLastPathComponent())
        let tree = TreeBuilder.tree(TreeBuilder.dir(home.appendingPathComponent("elsewhere"), bytes: 0))
        let findings = try await engine([RuleFixtures.pathsRule()], home: home, sizer: FileSystemPathSizer()).findings(in: tree)
        #expect(findings.isEmpty)
    }

    @Test func otherKindsProduceNothingYet() async throws {
        let rule = Rule(
            id: "test.artifact", name: "Artifacts", category: .languages, tier: .review,
            detect: Detect(kind: .artifact, names: ["node_modules"], markers: ["package.json"]),
            remove: Removal(kind: .trash), why: "Test.", restore: "Test.")
        let tree = TreeBuilder.tree(home: home, sizes: ["src/app/node_modules": 1_000])
        #expect(try await engine([rule]).findings(in: tree).isEmpty)
    }
}
