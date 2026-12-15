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

    static let artifactIds = [
        "node.modules", "rust.target", "python.venv", "terraform.providers", "swift.build", "cocoapods.pods", "gradle.build",
        "maven.target", "cmake.build", "composer.vendor", "dotnet.build", "node.build-output", "turbo.cache", "python.tool-caches",
    ]

    /// Every artifact rule of the catalog is in the list above, so each has its fixture tests.
    @Test func everyArtifactRuleIsCovered() throws {
        #expect(Set(try artifactRules().map(\.id)) == Set(Self.artifactIds))
    }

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
            // The matcher and the delete engine know plain file names and `*suffix` markers only.
            #expect(rule.detect.markers?.allSatisfy(ArtifactMarker.isValid) == true, "\(id)")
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

    @Test func swiftBuild() throws {
        try expectMatch("swift.build", artifact: ".build", marker: "Package.swift", wrongMarker: "package.json")
    }

    @Test func cocoaPods() throws {
        try expectMatch("cocoapods.pods", artifact: "Pods", marker: "Podfile", wrongMarker: "Podfile.lock")
    }

    @Test func gradleBuild() throws {
        for artifact in ["build", ".gradle"] {
            for marker in ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"] {
                try expectMatch("gradle.build", artifact: artifact, marker: marker, wrongMarker: "gradlew")
            }
        }
    }

    @Test func mavenTarget() throws {
        try expectMatch("maven.target", artifact: "target", marker: "pom.xml", wrongMarker: "Cargo.toml")
    }

    @Test func cmakeBuild() throws {
        for artifact in ["build", "cmake-build-debug", "cmake-build-release"] {
            try expectMatch("cmake.build", artifact: artifact, marker: "CMakeLists.txt", wrongMarker: "Makefile")
        }
    }

    @Test func composerVendor() throws {
        try expectMatch("composer.vendor", artifact: "vendor", marker: "composer.json", wrongMarker: "go.mod")
    }

    @Test func dotnetBuild() throws {
        for artifact in ["bin", "obj"] {
            for marker in ["App.csproj", "Lib.fsproj"] {
                try expectMatch("dotnet.build", artifact: artifact, marker: marker, wrongMarker: "App.sln")
            }
            // The suffix alone, a hidden file and a longer extension are not project files.
            for wrong in [".csproj", ".hidden.csproj", "App.csproj.user"] {
                try expectMatch("dotnet.build", artifact: artifact, marker: "App.csproj", wrongMarker: wrong)
            }
        }
    }

    @Test func nodeBuildOutput() throws {
        for artifact in [".next", ".nuxt", ".svelte-kit", ".angular", ".parcel-cache"] {
            try expectMatch("node.build-output", artifact: artifact, marker: "package.json", wrongMarker: "index.html")
        }
    }

    @Test func pythonToolCaches() throws {
        for artifact in [".mypy_cache", ".pytest_cache", ".ruff_cache", ".tox"] {
            for marker in ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"] {
                try expectMatch("python.tool-caches", artifact: artifact, marker: marker, wrongMarker: "package.json")
            }
        }
    }

    /// `__pycache__` lies in every source folder, mostly without a marker next to it, so the
    /// marker rule cannot cover it and no rule names it.
    @Test func pycacheIsNotCovered() throws {
        #expect(try artifactRules().allSatisfy { !($0.detect.names ?? []).contains("__pycache__") })
    }

    /// Only the cached task results are offered. The remote cache link and the logs stay.
    @Test func turboKeepsEverythingButTheCache() throws {
        let rule = try rule("turbo.cache")
        let size = try minSize(rule)
        var fixture = ArtifactFixture()
        fixture.addProject("work/mono/.turbo", marker: "package.json", bytes: 10, changedDaysAgo: 45)
        fixture.sizes["work/mono/.turbo/cache/abc.tar.zst"] = size
        fixture.sizes["work/mono/.turbo/config.json"] = 64
        fixture.sizes["work/mono/.turbo/daemon/log"] = size
        let found = fixture.findings(rule, among: try artifactRules())
        #expect(fixture.paths(found) == ["work/mono/.turbo/cache"])
        #expect(found.first?.bytes == size)

        var noMarker = ArtifactFixture()
        noMarker.addProject("work/mono/.turbo", marker: "turbo.jsonc", bytes: 10, changedDaysAgo: 45)
        noMarker.sizes["work/mono/.turbo/cache/abc.tar.zst"] = size
        #expect(noMarker.findings(rule, among: try artifactRules()).isEmpty)
    }

    // MARK: generic names and rules that share a name

    /// `build`, `bin`, `obj`, `target` and `vendor` are ordinary folder names. Without a marker
    /// of a rule next to them no rule of the catalog reports them.
    @Test func genericNamesWithoutAMarkerMatchNoRule() throws {
        let rules = try artifactRules()
        var f = ArtifactFixture()
        for name in ["build", "bin", "obj", "target", "vendor", "Pods", ".build", ".gradle"] {
            f.addProject("work/plain/" + name, marker: nil, bytes: 2_000_000_000)
            // A marker one level up or one level down is not next to the folder.
            f.addProject("work/outer/inner/" + name, marker: nil, bytes: 2_000_000_000)
        }
        for marker in ["pom.xml", "Cargo.toml", "CMakeLists.txt", "build.gradle", "composer.json", "App.csproj", "Podfile", "Package.swift"] {
            f.probe.existing.insert("/Users/example/work/outer/" + marker)
            f.probe.existing.insert("/Users/example/work/outer/inner/src/" + marker)
        }
        for rule in rules {
            #expect(f.findings(rule, among: rules).isEmpty, "\(rule.id)")
        }
    }

    /// A marker of another ecosystem does not make a generic folder an artifact.
    @Test func genericNamesNeedTheMarkerOfTheirOwnRule() throws {
        let rules = try artifactRules()
        var f = ArtifactFixture()
        f.addProject("work/node/build", marker: "package.json", bytes: 2_000_000_000)
        f.addProject("work/node/bin", marker: "package.json", bytes: 2_000_000_000)
        f.addProject("work/go/vendor", marker: "go.mod", bytes: 2_000_000_000)
        f.addProject("work/python/target", marker: "pyproject.toml", bytes: 2_000_000_000)
        for rule in rules {
            #expect(f.findings(rule, among: rules).isEmpty, "\(rule.id)")
        }
    }

    /// Paths every artifact rule of the catalog reports, with the rule that reports them.
    private func owners(_ f: ArtifactFixture, rules: [Rule]) -> [String: [String]] {
        var owners: [String: [String]] = [:]
        for rule in rules {
            for path in f.paths(f.findings(rule, among: rules)) { owners[path, default: []].append(rule.id) }
        }
        return owners
    }

    /// `target` belongs to Cargo next to `Cargo.toml` and to Maven next to `pom.xml`, `build`
    /// to CMake next to `CMakeLists.txt` and to Gradle next to a Gradle script.
    @Test func rulesThatShareANameKeepToTheirOwnMarker() throws {
        let rules = try artifactRules()
        var f = ArtifactFixture()
        f.addProject("work/crate/target", marker: "Cargo.toml", bytes: 2_000_000_000)
        f.addProject("work/service/target", marker: "pom.xml", bytes: 2_000_000_000)
        f.addProject("work/native/build", marker: "CMakeLists.txt", bytes: 2_000_000_000)
        f.addProject("work/android/build", marker: "build.gradle.kts", bytes: 2_000_000_000)
        #expect(
            owners(f, rules: rules) == [
                "work/crate/target": ["rust.target"], "work/service/target": ["maven.target"],
                "work/native/build": ["cmake.build"], "work/android/build": ["gradle.build"],
            ])
    }

    /// With the markers of two rules in one folder the directory is reported once, by the rule
    /// whose id sorts first, whatever order the rules are given in.
    @Test func aDirectoryTwoRulesClaimIsReportedOnceByTheFirstId() throws {
        let rules = try artifactRules()
        var f = ArtifactFixture()
        f.addProject("work/mixed/target", marker: "Cargo.toml", bytes: 2_000_000_000)
        f.probe.existing.insert("/Users/example/work/mixed/pom.xml")
        f.addProject("work/both/build", marker: "CMakeLists.txt", bytes: 2_000_000_000)
        f.probe.existing.insert("/Users/example/work/both/build.gradle")
        let expected = ["work/mixed/target": ["maven.target"], "work/both/build": ["cmake.build"]]
        #expect(owners(f, rules: rules) == expected)
        #expect(owners(f, rules: rules.reversed()) == expected)
        let total = rules.flatMap { f.findings($0, among: rules.reversed()) }.reduce(0) { $0 + $1.bytes }
        #expect(total == 4_000_000_000)
    }

    /// `Pods` and `vendor` are often committed. A folder git tracks is not offered.
    @Test func committedPodsAndVendorAreNotMatched() throws {
        let rules = try artifactRules()
        var f = ArtifactFixture()
        f.addProject("work/ios/Pods", marker: "Podfile", bytes: 2_000_000_000)
        f.addProject("work/php/vendor", marker: "composer.json", bytes: 2_000_000_000)
        f.addProject("work/ios-clean/Pods", marker: "Podfile", bytes: 2_000_000_000)
        for project in ["ios", "php", "ios-clean"] { f.probe.existing.insert("/Users/example/work/\(project)/.git") }
        f.git.tracked = ["/Users/example/work/ios|Pods", "/Users/example/work/php|vendor"]
        #expect(owners(f, rules: rules) == ["work/ios-clean/Pods": ["cocoapods.pods"]])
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
