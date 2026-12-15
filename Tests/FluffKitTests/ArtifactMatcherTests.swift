import Foundation
import Testing

@testable import FluffKit

@Suite struct ArtifactMatcherTests {
    // MARK: staleness

    @Test func staleProjectIsFound() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json", bytes: 7_000_000, changedDaysAgo: 60)
        let findings = f.findings(ArtifactFixture.rule())

        #expect(findings.count == 1)
        #expect(f.paths(findings) == ["work/app/node_modules"])
        #expect(findings.first?.bytes == 7_000_000)
        #expect(findings.first?.lastUsed == f.daysAgo(60))
        #expect(findings.first?.items.first?.inode != nil)
        #expect(findings.first?.preselected == false)
    }

    @Test func staleArtifactOfASafeRuleIsPreselected() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json", changedDaysAgo: 60)
        #expect(f.findings(ArtifactFixture.rule(tier: .safe)).first?.preselected == true)
    }

    @Test func freshProjectIsListedButNeverPreselected() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json", changedDaysAgo: 2)
        let findings = f.findings(ArtifactFixture.rule(tier: .safe))

        #expect(findings.count == 1)
        #expect(f.paths(findings) == ["work/app/node_modules"])
        #expect(findings.first?.preselected == false)
        #expect(f.matcher.matches(for: ArtifactFixture.rule(), among: [], in: f.tree, now: f.now).map(\.isStale) == [false])
    }

    @Test func staleAndFreshProjectsAreSeparateFindings() {
        var f = ArtifactFixture()
        f.addProject("work/old/node_modules", marker: "package.json", bytes: 3_000_000, changedDaysAgo: 400)
        f.addProject("work/new/node_modules", marker: "package.json", bytes: 9_000_000, changedDaysAgo: 1)
        let findings = f.findings(ArtifactFixture.rule(tier: .safe))

        #expect(findings.map(\.preselected) == [true, false])
        #expect(findings.map(\.bytes) == [3_000_000, 9_000_000])
        #expect(f.paths(Array(findings.prefix(1))) == ["work/old/node_modules"])
        #expect(f.paths(Array(findings.suffix(1))) == ["work/new/node_modules"])
    }

    @Test func staleDaysIsSetPerRule() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json", changedDaysAgo: 15)
        let byDefault = f.matcher.matches(for: ArtifactFixture.rule(), among: [], in: f.tree, now: f.now)
        let tenDays = f.matcher.matches(for: ArtifactFixture.rule(staleDays: 10), among: [], in: f.tree, now: f.now)
        #expect(byDefault.map(\.isStale) == [false])
        #expect(tenDays.map(\.isStale) == [true])
    }

    @Test func unknownProjectActivityCountsAsFresh() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json", changedDaysAgo: nil)
        let findings = f.findings(ArtifactFixture.rule(tier: .safe))
        #expect(findings.map(\.preselected) == [false])
        #expect(findings.first?.lastUsed == nil)
    }

    // MARK: what never matches

    @Test func missingMarkerFileGivesNothing() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: nil)
        f.addProject("work/rust/node_modules", marker: "Cargo.toml")
        #expect(f.findings(ArtifactFixture.rule()).isEmpty)
    }

    @Test func aDirectoryWithTheNameButNoMarkerIsStillSearched() {
        var f = ArtifactFixture()
        f.sizes["dist/readme"] = 2_000_000
        f.addProject("dist/app/node_modules", marker: "package.json")
        let dist = ArtifactFixture.rule(id: "test.dist", names: ["dist"])
        #expect(f.paths(f.findings(ArtifactFixture.rule(), among: [dist])) == ["dist/app/node_modules"])
    }

    @Test func nestedArtifactIsNotMatched() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json")
        f.addProject("work/app/node_modules/dep/node_modules", marker: "package.json")
        let findings = f.findings(ArtifactFixture.rule())
        #expect(f.paths(findings) == ["work/app/node_modules"])
        #expect(findings.first?.bytes == 10_000_000)
    }

    @Test func artifactInsideAnArtifactOfAnotherRuleIsNotMatched() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json")
        f.addProject("work/app/node_modules/native/target", marker: "Cargo.toml")
        f.addProject("work/tool/target", marker: "Cargo.toml")
        let node = ArtifactFixture.rule()
        let rust = ArtifactFixture.rule(id: "test.target", names: ["target"], markers: ["Cargo.toml"])
        #expect(f.paths(f.findings(rust, among: [node, rust])) == ["work/tool/target"])
    }

    @Test func trackedDirectoryIsNotMatched() {
        var f = ArtifactFixture()
        f.addProject("work/app/dist", marker: "package.json")
        f.addProject("work/other/dist", marker: "package.json")
        f.probe.existing.insert("/Users/example/work/app/.git")
        f.probe.existing.insert("/Users/example/work/other/.git")
        f.git.tracked = ["/Users/example/work/app|dist"]
        let rule = ArtifactFixture.rule(names: ["dist"])
        #expect(f.paths(f.findings(rule)) == ["work/other/dist"])
    }

    @Test func directoryTrackedByAnOuterRepositoryIsNotMatched() {
        var f = ArtifactFixture()
        f.addProject("mono/packages/a/dist", marker: "package.json")
        f.probe.existing.insert("/Users/example/mono/.git")
        f.git.tracked = ["/Users/example/mono|packages/a/dist"]
        #expect(f.findings(ArtifactFixture.rule(names: ["dist"])).isEmpty)
    }

    @Test func aGitCheckThatFailsCountsAsTracked() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json")
        f.addProject("plain/app/node_modules", marker: "package.json")
        f.probe.existing.insert("/Users/example/work/app/.git")
        f.git.fails = true
        #expect(f.paths(f.findings(ArtifactFixture.rule())) == ["plain/app/node_modules"])
    }

    @Test func artifactHoldingARepositoryIsNotMatched() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json")
        f.sizes["work/app/node_modules/dep/.git/objects"] = 2_000_000
        #expect(f.findings(ArtifactFixture.rule()).isEmpty)
    }

    @Test func nothingInsideLibraryApplicationsHiddenOrProtectedFolders() {
        var f = ArtifactFixture()
        for path in [
            "Library/Application Support/App/node_modules", "Applications/Tool/node_modules",
            ".nvm/versions/lib/node_modules", "work/.cache/app/node_modules", "Documents/app/node_modules",
            "Desktop/app/node_modules", "Pictures/app/node_modules",
        ] {
            f.addProject(path, marker: "package.json")
        }
        #expect(f.findings(ArtifactFixture.rule()).isEmpty)
    }

    @Test func hiddenArtifactNamesAreMatched() {
        var f = ArtifactFixture()
        f.addProject("work/api/.venv", marker: "pyproject.toml")
        let rule = ArtifactFixture.rule(names: [".venv"], markers: ["requirements.txt", "pyproject.toml"])
        #expect(f.paths(f.findings(rule)) == ["work/api/.venv"])
    }

    @Test func ignoredPathsAreDropped() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json")
        f.addProject("keep/app/node_modules", marker: "package.json")
        f.ignore = IgnoreList(rules: [], paths: ["~/keep"])
        #expect(f.paths(f.findings(ArtifactFixture.rule())) == ["work/app/node_modules"])
    }

    @Test func minSizeHidesSmallFindings() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: "package.json", bytes: 999_999)
        #expect(f.findings(ArtifactFixture.rule(minSize: "1MB")).isEmpty)
        #expect(f.findings(ArtifactFixture.rule(minSize: "500KB")).count == 1)
    }

    @Test func markerSeenInTheTreeNeedsNoProbe() {
        var f = ArtifactFixture()
        f.addProject("work/app/node_modules", marker: nil)
        f.sizes["work/app/package.json"] = 1_500_000
        #expect(f.paths(f.findings(ArtifactFixture.rule())) == ["work/app/node_modules"])
    }

    // MARK: suffix markers

    @Test func suffixMarkerIsFoundByListingTheProject() {
        var f = ArtifactFixture()
        f.addProject("work/api/bin", marker: "Api.csproj")
        f.addProject("work/other/bin", marker: "Makefile")
        f.addProject("work/hidden/bin", marker: ".csproj")
        let rule = ArtifactFixture.rule(names: ["bin"], markers: ["*.csproj"])
        #expect(f.paths(f.findings(rule)) == ["work/api/bin"])
    }

    @Test func suffixMarkerSeenInTheTreeNeedsNoProbe() {
        var f = ArtifactFixture()
        f.addProject("work/api/bin", marker: nil)
        f.sizes["work/api/Api.csproj"] = 1_500_000
        #expect(f.paths(f.findings(ArtifactFixture.rule(names: ["bin"], markers: ["*.csproj"]))) == ["work/api/bin"])
    }

    @Test func markersThatAreNotPlainNamesOrSuffixesMatchNothing() {
        var f = ArtifactFixture()
        f.addProject("work/api/bin", marker: "Api.csproj")
        for marker in ["*", "*csproj", "Api.*", "*.cs*", "?pi.csproj", "*/Api.csproj", ""] {
            #expect(f.findings(ArtifactFixture.rule(names: ["bin"], markers: [marker])).isEmpty, "\(marker)")
        }
    }

    @Test func markerNamesAreCompared() {
        #expect(ArtifactMarker.matches("package.json", name: "package.json"))
        #expect(!ArtifactMarker.matches("package.json", name: "package.json5"))
        #expect(ArtifactMarker.matches("*.csproj", name: "App.csproj"))
        #expect(!ArtifactMarker.matches("*.csproj", name: ".csproj"))
        #expect(!ArtifactMarker.matches("*.csproj", name: ".App.csproj"))
        #expect(!ArtifactMarker.matches("*.csproj", name: "App.csproj.user"))
        #expect(!ArtifactMarker.matches("*.csproj", name: "App.CSPROJ"))
        #expect(ArtifactMarker.suffix(of: "*.fsproj") == ".fsproj")
        #expect(ArtifactMarker.suffix(of: "pom.xml") == nil)
    }

    // MARK: rules that share a name

    @Test func aDirectoryTwoRulesClaimGoesToTheFirstId() {
        var f = ArtifactFixture()
        f.addProject("work/mixed/target", marker: "Cargo.toml")
        f.probe.existing.insert("/Users/example/work/mixed/pom.xml")
        f.addProject("work/crate/target", marker: "Cargo.toml")
        let maven = ArtifactFixture.rule(id: "a.maven", names: ["target"], markers: ["pom.xml"])
        let rust = ArtifactFixture.rule(id: "b.rust", names: ["target"], markers: ["Cargo.toml"])
        for rules in [[maven, rust], [rust, maven]] {
            #expect(f.paths(f.findings(maven, among: rules)) == ["work/mixed/target"])
            #expect(f.paths(f.findings(rust, among: rules)) == ["work/crate/target"])
        }
    }

    @Test func treeOutsideHomeGivesNothing() {
        let f = ArtifactFixture()
        let tree = TreeBuilder.tree(home: URL(fileURLWithPath: "/Volumes/other"), sizes: ["app/node_modules/x": 5_000_000])
        #expect(f.matcher.findings(for: ArtifactFixture.rule(), among: [], in: tree, now: f.now).isEmpty)
    }

    // MARK: on disk, through the scanner and the engine

    private func scan(_ home: URL) async -> SizeTree? {
        for await event in DiskScanner().scan(home, mode: .full) {
            if case .finished(let tree) = event { return tree }
        }
        return nil
    }

    private func touch(_ url: URL, daysAgo: Double) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url.path)
    }

    @Test func engineFindsStaleAndFreshProjectsFromAScan() async throws {
        let home = try RuleFixtures.makeTempHome()
        for (project, age) in [("work/old", 90.0), ("work/new", 1.0)] {
            try RuleFixtures.writeFile("\(project)/node_modules/dep/blob.bin", bytes: 2_000_000, in: home)
            try touch(try RuleFixtures.writeFile("\(project)/package.json", bytes: 20, in: home), daysAgo: age)
            try touch(try RuleFixtures.writeFile("\(project)/src/index.js", bytes: 20, in: home), daysAgo: age + 5)
        }
        try RuleFixtures.writeFile("work/bare/node_modules/dep/blob.bin", bytes: 2_000_000, in: home)
        let tree = try #require(await scan(home))

        let runner = FakeRunner([:])
        let rule = ArtifactFixture.rule(tier: .safe)
        let engine = RuleEngine(catalog: try RuleCatalog(rules: [rule]), home: home, runner: runner)
        let findings = await engine.evaluate(tree).findings

        #expect(findings.map(\.preselected) == [true, false])
        #expect(findings.first?.items.map(\.url.path).allSatisfy { $0.hasSuffix("work/old/node_modules") } == true)
        #expect(findings.last?.items.map(\.url.path).allSatisfy { $0.hasSuffix("work/new/node_modules") } == true)
        #expect(findings.allSatisfy { $0.items.count == 1 && $0.bytes >= 2_000_000 })
        #expect(runner.calls.isEmpty)
    }

    // MARK: probe

    @Test func probeReadsTheNewestOwnFileAndSkipsArtifactsAndGit() throws {
        let home = try RuleFixtures.makeTempHome()
        try touch(try RuleFixtures.writeFile("app/package.json", bytes: 10, in: home), daysAgo: 80)
        try touch(try RuleFixtures.writeFile("app/src/deep/main.js", bytes: 10, in: home), daysAgo: 40)
        try RuleFixtures.writeFile("app/node_modules/dep/index.js", bytes: 10, in: home)
        try RuleFixtures.writeFile("app/packages/a/node_modules/dep/index.js", bytes: 10, in: home)
        try RuleFixtures.writeFile("app/.git/FETCH_HEAD", bytes: 10, in: home)
        try RuleFixtures.writeFile("app/.DS_Store", bytes: 10, in: home)
        let outside = try RuleFixtures.writeFile("elsewhere/new.txt", bytes: 10, in: home)
        try FileManager.default.createSymbolicLink(
            at: home.appendingPathComponent("app/link"), withDestinationURL: outside.deletingLastPathComponent())

        let probe = ArtifactFileSystemProbe()
        let project = home.appendingPathComponent("app")
        let newest = try #require(probe.newestChange(in: project, skipping: ["node_modules", ".git", ".DS_Store"]))
        #expect(abs(newest.timeIntervalSinceNow + 40 * 86_400) < 60)

        #expect(probe.entryExists(at: project.appendingPathComponent("package.json")))
        #expect(!probe.entryExists(at: project.appendingPathComponent("Cargo.toml")))
        #expect(probe.newestChange(in: home.appendingPathComponent("missing"), skipping: []) == nil)
    }

    /// A folder that only shares its name with an artifact is the project's own work. The same
    /// name next to its marker is build output and says nothing about work on the project.
    @Test func probeCountsGenericFoldersUnlessTheirMarkerIsNextToThem() throws {
        let home = try RuleFixtures.makeTempHome()
        try touch(try RuleFixtures.writeFile("app/package.json", bytes: 10, in: home), daysAgo: 80)
        try touch(try RuleFixtures.writeFile("app/bin/cli.js", bytes: 10, in: home), daysAgo: 20)
        try touch(try RuleFixtures.writeFile("app/native/Tool.csproj", bytes: 10, in: home), daysAgo: 70)
        try touch(try RuleFixtures.writeFile("app/native/bin/tool.dll", bytes: 10, in: home), daysAgo: 1)
        try touch(try RuleFixtures.writeFile("app/node_modules/dep/index.js", bytes: 10, in: home), daysAgo: 1)
        let shapes = [
            ArtifactShape(names: ["bin", "obj"], markers: ["*.csproj"]),
            ArtifactShape(names: ["node_modules"], markers: ["package.json"]),
        ]
        let probe = ArtifactFileSystemProbe()
        let project = home.appendingPathComponent("app")
        let newest = try #require(probe.newestChange(in: project, skipping: [".git"], artifacts: shapes))
        #expect(abs(newest.timeIntervalSinceNow + 20 * 86_400) < 60)
        #expect(probe.entryNames(in: project.appendingPathComponent("native")).sorted() == ["Tool.csproj", "bin"])
        #expect(probe.entryNames(in: home.appendingPathComponent("missing")).isEmpty)
    }

    @Test func probeGivesNoAnswerPastItsEntryLimit() throws {
        let home = try RuleFixtures.makeTempHome()
        for index in 0..<5 { try RuleFixtures.writeFile("app/file\(index).txt", bytes: 1, in: home) }
        let project = home.appendingPathComponent("app")
        #expect(ArtifactFileSystemProbe(entryLimit: 4).newestChange(in: project, skipping: []) == nil)
        #expect(ArtifactFileSystemProbe(entryLimit: 5).newestChange(in: project, skipping: []) != nil)
    }
}
