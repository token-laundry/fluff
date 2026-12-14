import Foundation
import Testing

@testable import FluffKit

@Suite struct ByteSizeTests {
    @Test(arguments: [
        ("0B", Int64(0)),
        ("512", 512),
        ("500MB", 500_000_000),
        ("1.5GB", 1_500_000_000),
        ("12kB", 12_000),
        ("1 GiB", 1_073_741_824),
        ("2TB", 2_000_000_000_000),
        ("3.972GB", 3_972_000_000),
    ])
    func parses(text: String, bytes: Int64) {
        #expect(ByteSize.parse(text) == bytes)
    }

    @Test(arguments: ["", "GB", "abc", "1.2.3MB", "12 parsecs", "-5MB"])
    func rejects(text: String) {
        #expect(ByteSize.parse(text) == nil)
    }

    @Test func findsTheFirstSizeInText() {
        #expect(ByteSize.first(in: "3.972GB (52%)") == 3_972_000_000)
        #expect(ByteSize.first(in: "Total: 1.2 GB") == 1_200_000_000)
        #expect(ByteSize.first(in: "392 entries, 15.98GB") == 15_980_000_000)
        #expect(ByteSize.first(in: "1234") == 1234)
        #expect(ByteSize.first(in: "no size") == nil)
    }
}

@Suite struct IgnoreListTests {
    let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)

    @Test func missingFileIsEmpty() throws {
        let url = try RuleFixtures.makeTempHome().appendingPathComponent("ignore.json")
        #expect(try IgnoreList.load(from: url) == .empty)
    }

    @Test func loadsRulesAndPaths() throws {
        let directory = try RuleFixtures.makeTempHome()
        let url = directory.appendingPathComponent("ignore.json")
        try Data(#"{"rules":["go.build-cache"],"paths":["~/Library/Caches/x"]}"#.utf8).write(to: url)
        let list = try IgnoreList.load(from: url)
        #expect(list.rules == ["go.build-cache"])
        #expect(list.paths == ["~/Library/Caches/x"])

        try Data(#"{"rules":["a.b"]}"#.utf8).write(to: url)
        #expect(try IgnoreList.load(from: url).paths.isEmpty)
    }

    @Test func brokenFileThrows() throws {
        let url = try RuleFixtures.makeTempHome().appendingPathComponent("ignore.json")
        try Data("{ nope".utf8).write(to: url)
        #expect(throws: (any Error).self) { try IgnoreList.load(from: url) }
    }

    @Test func defaultLocationIsUnderApplicationSupport() {
        #expect(IgnoreList.defaultLocation(home: home).path == "/Users/example/Library/Application Support/Fluff/ignore.json")
    }

    @Test func pathOverlapInBothDirections() {
        let list = IgnoreList(rules: [], paths: ["~/Library/Caches/test/keep"])
        #expect(list.ignores(home.appendingPathComponent("Library/Caches/test/keep"), home: home))
        #expect(list.ignores(home.appendingPathComponent("Library/Caches/test/keep/inner"), home: home))
        #expect(list.ignores(home.appendingPathComponent("Library/Caches/test"), home: home))
        #expect(!list.ignores(home.appendingPathComponent("Library/Caches/test/keeper"), home: home))
        #expect(!list.ignores(home.appendingPathComponent("Library/Caches/other"), home: home))
    }

    @Test func ignoredPathsAndRulesProduceNoFindings() async throws {
        let tree = TreeBuilder.tree(
            home: home, sizes: ["Library/Caches/a.ShipIt": 100, "Library/Caches/b.ShipIt": 200, "Library/Caches/test": 50])
        let globRule = RuleFixtures.pathsRule(id: "test.shipit", paths: ["~/Library/Caches/*.ShipIt"])
        let plainRule = RuleFixtures.pathsRule()
        let ignore = IgnoreList(rules: [plainRule.id], paths: ["~/Library/Caches/b.ShipIt"])
        let engine = RuleEngine(
            catalog: try RuleCatalog(rules: [globRule, plainRule]), ignore: ignore, home: home, sizer: EmptySizer(),
            runner: FakeRunner([:]))
        let findings = try await engine.findings(in: tree)
        #expect(findings.map(\.rule.id) == ["test.shipit"])
        #expect(findings.first?.bytes == 100)

        let ignoreAll = IgnoreList(rules: [], paths: ["~/Library/Caches"])
        let quiet = RuleEngine(
            catalog: try RuleCatalog(rules: [globRule, plainRule]), ignore: ignoreAll, home: home, sizer: EmptySizer(),
            runner: FakeRunner([:]))
        #expect(try await quiet.findings(in: tree).isEmpty)
    }
}
