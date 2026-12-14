import Foundation
import Testing

@testable import FluffKit

/// Fixture tests for the bundled artifact and downloads rules: one match and one non-match per rule.
/// Trees are built by hand, nothing touches the disk.
@Suite struct ArtifactDownloadsCatalogTests {
    private func rule(_ id: String) throws -> Rule {
        try #require(try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory).rule(id: id))
    }

    private func artifactRules() throws -> [Rule] {
        try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory).rules.filter { $0.detect.kind == .artifact }
    }

    private func minSize(_ rule: Rule) throws -> Int64 {
        try #require(rule.minSize.flatMap(ByteSize.parse))
    }

    static let artifactIds = ["node.modules", "rust.target", "python.venv", "terraform.providers"]

    @Test func rulesLoadWithoutIssues() throws {
        for id in Self.artifactIds + ["downloads.installers"] {
            let rule = try rule(id)
            #expect(RuleValidator.issues(for: rule).isEmpty, "\(id)")
            #expect(rule.tier == .review, "\(id)")
            #expect(rule.remove.kind == .trash, "\(id)")
            #expect(rule.minSize.flatMap(ByteSize.parse) != nil, "\(id)")
        }
        for id in Self.artifactIds {
            let rule = try rule(id)
            #expect(rule.category == .languages, "\(id)")
            #expect(rule.detect.staleDays == ArtifactMatcher.defaultStaleDays, "\(id)")
            // The delete engine probes markers as plain file names.
            #expect(rule.detect.markers?.allSatisfy { !$0.contains("/") && !PathPattern.isGlob($0) } == true, "\(id)")
        }
        #expect(try rule("downloads.installers").category == .system)
    }

    /// A stale project matches. The same folder without its marker file, or below the rule's
    /// minimum size, does not.
    private func expectMatch(_ id: String, artifact: String, marker: String, wrongMarker: String) throws {
        let rule = try rule(id)
        let size = try minSize(rule)
        let others = try artifactRules()

        var match = ArtifactFixture()
        match.addProject("work/project/" + artifact, marker: marker, bytes: size, changedDaysAgo: 45)
        let found = match.findings(rule, among: others)
        #expect(match.paths(found) == ["work/project/" + artifact], "\(id)")
        #expect(found.first?.bytes == size, "\(id)")
        #expect(found.first?.preselected == false, "\(id)")

        var noMarker = ArtifactFixture()
        noMarker.addProject("work/project/" + artifact, marker: wrongMarker, bytes: size * 2, changedDaysAgo: 45)
        #expect(noMarker.findings(rule, among: others).isEmpty, "\(id)")

        var small = ArtifactFixture()
        small.addProject("work/project/" + artifact, marker: marker, bytes: size - 1, changedDaysAgo: 45)
        #expect(small.findings(rule, among: others).isEmpty, "\(id)")
    }

    @Test func nodeModules() throws {
        try expectMatch("node.modules", artifact: "node_modules", marker: "package.json", wrongMarker: "Cargo.toml")
    }

    @Test func rustTarget() throws {
        try expectMatch("rust.target", artifact: "target", marker: "Cargo.toml", wrongMarker: "pom.xml")
    }

    @Test func pythonVenv() throws {
        for marker in ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"] {
            try expectMatch("python.venv", artifact: ".venv", marker: marker, wrongMarker: "package.json")
        }
    }

    /// Only the provider plugins are offered. The workspace selection, the backend state
    /// pointer and the modules inside `.terraform` are never part of the finding.
    @Test func terraformKeepsWorkspaceBackendAndModules() throws {
        let rule = try rule("terraform.providers")
        let size = try minSize(rule)
        var fixture = ArtifactFixture()
        fixture.addProject("infra/stack/.terraform", marker: ".terraform.lock.hcl", bytes: 10, changedDaysAgo: 45)
        fixture.sizes["infra/stack/.terraform/providers/registry/plugin"] = size
        fixture.sizes["infra/stack/.terraform/modules/vpc/main.tf"] = size
        fixture.sizes["infra/stack/.terraform/environment"] = 8
        fixture.sizes["infra/stack/.terraform/terraform.tfstate"] = 64
        let found = fixture.findings(rule, among: try artifactRules())
        #expect(fixture.paths(found) == ["infra/stack/.terraform/providers"])
        #expect(found.first?.bytes == size)

        var noLock = ArtifactFixture()
        noLock.addProject("infra/stack/.terraform", marker: "main.tf", bytes: 10, changedDaysAgo: 45)
        noLock.sizes["infra/stack/.terraform/providers/registry/plugin"] = size
        #expect(noLock.findings(rule, among: try artifactRules()).isEmpty)
    }

    @Test func nodeModulesInsideARustTargetAreNotMatched() throws {
        var f = ArtifactFixture()
        let size = try minSize(try rule("node.modules"))
        f.addProject("work/tool/target", marker: "Cargo.toml", bytes: size)
        f.addProject("work/tool/target/doc/node_modules", marker: "package.json", bytes: size)
        #expect(f.findings(try rule("node.modules"), among: try artifactRules()).isEmpty)
    }

    @Test func downloadsInstallersMatchOldDiskImagesAndPackages() async throws {
        let rule = try rule("downloads.installers")
        let size = try minSize(rule)
        let tree = DownloadsFixture.tree([
            .init(name: "App.dmg", bytes: size, ageDays: 31),
            .init(name: "Driver.pkg", bytes: size, ageDays: 200),
            .init(name: "Xcode.xip", bytes: size, ageDays: 200),
        ])
        let finding = try #require(await DownloadsFixture.matcher().finding(for: rule, in: tree, now: DownloadsFixture.now))
        #expect(finding.items.map(\.url.lastPathComponent).sorted() == ["App.dmg", "Driver.pkg", "Xcode.xip"])
        #expect(finding.bytes == size * 3)
        #expect(!finding.preselected)
    }

    @Test func downloadsInstallersDoNotMatchRecentFilesOrOtherTypes() async throws {
        let rule = try rule("downloads.installers")
        let size = try minSize(rule) * 4
        let tree = DownloadsFixture.tree([
            .init(name: "App.dmg", bytes: size, ageDays: 29),
            .init(name: "export.zip", bytes: size, ageDays: 400),
            .init(name: "movie.mov", bytes: size, ageDays: 400),
            .init(name: "report.pdf", bytes: size, ageDays: 400),
        ])
        #expect(await DownloadsFixture.matcher().finding(for: rule, in: tree, now: DownloadsFixture.now) == nil)
    }
}
