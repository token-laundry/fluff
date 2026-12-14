import Foundation
import Testing

@testable import FluffKit

/// Fixture tests for the AI, container, app, browser, design, cloud and system rules:
/// one match and one non-match each. Trees are built by hand, nothing touches the disk.
@Suite struct AppCatalogTests {
    let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)

    /// A `paths` rule with a tree location it must find and one it must ignore.
    struct PathsCase: Sendable, CustomTestStringConvertible {
        let id: String
        /// Home relative file paths that make the rule match.
        let match: [String]
        /// Home relative paths of the items the finding must hold.
        let expected: [String]
        /// Home relative file paths that look close but must not match.
        let nonMatch: [String]

        var testDescription: String { id }
    }

    static let pathsCases: [PathsCase] = [
        // AI
        PathsCase(
            id: "squirrel.updater-cache",
            match: ["Library/Caches/com.example.app.ShipIt/update.zip"],
            expected: ["Library/Caches/com.example.app.ShipIt"],
            nonMatch: ["Library/Caches/com.example.app/update.zip", "Library/Caches/ShipIt.old/update.zip"]),
        PathsCase(
            id: "claude.vm-image",
            match: ["Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img", "Library/Application Support/Claude/vm_bundles/claudevm.bundle/.rootfs.img.origin", "Library/Application Support/Claude/vm_bundles/claudevm.bundle/vmlinuz"],
            expected: ["Library/Application Support/Claude/vm_bundles/claudevm.bundle/.rootfs.img.origin", "Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img", "Library/Application Support/Claude/vm_bundles/claudevm.bundle/vmlinuz"],
            nonMatch: [
                "Library/Application Support/Claude/vm_bundles/claudevm.bundle/sessiondata.img", "Library/Application Support/Claude/vm_bundles/claudevm.bundle/machineIdentifier", "Library/Application Support/Claude/vm_bundles/claudevm.bundle/macAddress", "Library/Application Support/Claude/vm_bundles/claudevm.bundle/efivars.fd",
                "Library/Application Support/Claude/vm_bundles/warm/state", "Library/Application Support/Claude/config.json",
            ]),
        PathsCase(
            id: "huggingface.xet-cache",
            match: [".cache/huggingface/xet/shard"],
            expected: [".cache/huggingface/xet"],
            nonMatch: [".cache/huggingface/hub/models", ".cache/huggingface/token"]),
        PathsCase(
            id: "ollama.models",
            match: [".ollama/models/blobs/sha256-0"],
            expected: [".ollama/models"],
            nonMatch: [".ollama/history", ".ollama/id_ed25519"]),
        PathsCase(
            id: "huggingface.hub-cache",
            match: [".cache/huggingface/hub/models--example/blob"],
            expected: [".cache/huggingface/hub"],
            nonMatch: [".cache/huggingface/xet/shard", ".cache/huggingface/token"]),
        PathsCase(
            id: "lmstudio.models",
            match: [".lmstudio/models/publisher/model/model.gguf"],
            expected: [".lmstudio/models"],
            nonMatch: [".lmstudio/conversations/chat.json", ".lmstudio/settings.json"]),
        // Containers
        PathsCase(
            id: "lima.download-cache",
            match: ["Library/Caches/lima/download/by-url-sha256/image"],
            expected: ["Library/Caches/lima"],
            nonMatch: [".lima/default/diffdisk", ".lima/_config/user"]),
        PathsCase(
            id: "colima.download-cache",
            match: ["Library/Caches/colima/caches/image"],
            expected: ["Library/Caches/colima"],
            nonMatch: [".colima/default/colima.yaml", ".colima/_lima/colima/diffdisk"]),
        // Apps
        PathsCase(
            id: "spotify.cache",
            match: ["Library/Caches/com.spotify.client/Data/chunk"],
            expected: ["Library/Caches/com.spotify.client"],
            nonMatch: ["Library/Application Support/Spotify/PersistentCache/Storage/chunk", "Library/Application Support/Spotify/prefs"]),
        PathsCase(
            id: "slack.cache",
            match: ["Library/Application Support/Slack/Cache/data_0", "Library/Application Support/Slack/Code Cache/js/index"],
            expected: ["Library/Application Support/Slack/Cache", "Library/Application Support/Slack/Code Cache"],
            nonMatch: ["Library/Application Support/Slack/IndexedDB/store", "Library/Application Support/Slack/Cookies"]),
        PathsCase(
            id: "discord.cache",
            match: ["Library/Application Support/discord/Cache/data_0", "Library/Application Support/discord/GPUCache/data_1"],
            expected: ["Library/Application Support/discord/Cache", "Library/Application Support/discord/GPUCache"],
            nonMatch: ["Library/Application Support/discord/Local Storage/leveldb", "Library/Application Support/discord/settings.json"]),
        PathsCase(
            id: "zoom.cache",
            match: ["Library/Caches/us.zoom.xos/Cache.db"],
            expected: ["Library/Caches/us.zoom.xos"],
            nonMatch: ["Library/Application Support/zoom.us/data/chat.db", "Library/Caches/us.zoom.xos.other/Cache.db"]),
        PathsCase(
            id: "vscode.cache",
            match: ["Library/Application Support/Code/CachedData/build/chrome", "Library/Application Support/Code/CachedExtensionVSIXs/ext"],
            expected: ["Library/Application Support/Code/CachedData", "Library/Application Support/Code/CachedExtensionVSIXs"],
            nonMatch: ["Library/Application Support/Code/User/settings.json", "Library/Application Support/Code/User/workspaceStorage/state.vscdb"]),
        PathsCase(
            id: "jetbrains.system-cache",
            match: ["Library/Caches/JetBrains/IntelliJIdea2025.1/caches/content.dat"],
            expected: ["Library/Caches/JetBrains/IntelliJIdea2025.1"],
            nonMatch: ["Library/Application Support/JetBrains/IntelliJIdea2025.1/options/ide.xml", "Library/Logs/JetBrains/IntelliJIdea2025.1/idea.log"]),
        // Browsers
        PathsCase(
            id: "safari.cache",
            match: ["Library/Caches/com.apple.Safari/WebKitCache/blob", "Library/Containers/com.apple.Safari/Data/Library/Caches/blob"],
            expected: ["Library/Caches/com.apple.Safari", "Library/Containers/com.apple.Safari/Data/Library/Caches"],
            nonMatch: ["Library/Safari/History.db", "Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"]),
        PathsCase(
            id: "chrome.cache",
            match: ["Library/Caches/Google/Chrome/Default/Cache/data_0"],
            expected: ["Library/Caches/Google/Chrome"],
            nonMatch: ["Library/Application Support/Google/Chrome/Default/Cookies", "Library/Caches/Google/Chrome Canary/Default/Cache/data_0"]),
        PathsCase(
            id: "firefox.cache",
            match: ["Library/Caches/Firefox/Profiles/abc.default-release/cache2/entries/0", "Library/Caches/Firefox/Profiles/abc.default-release/startupCache/startupCache.8.little"],
            expected: ["Library/Caches/Firefox/Profiles/abc.default-release/cache2", "Library/Caches/Firefox/Profiles/abc.default-release/startupCache"],
            nonMatch: ["Library/Application Support/Firefox/Profiles/abc.default-release/cookies.sqlite", "Library/Caches/Firefox/Profiles/abc.default-release/safebrowsing/list"]),
        PathsCase(
            id: "edge.cache",
            match: ["Library/Caches/Microsoft Edge/Default/Cache/data_0"],
            expected: ["Library/Caches/Microsoft Edge"],
            nonMatch: ["Library/Application Support/Microsoft Edge/Default/History", "Library/Caches/Microsoft Edge Beta/Default/Cache/data_0"]),
        PathsCase(
            id: "brave.cache",
            match: ["Library/Caches/BraveSoftware/Brave-Browser/Default/Cache/data_0"],
            expected: ["Library/Caches/BraveSoftware/Brave-Browser"],
            nonMatch: ["Library/Application Support/BraveSoftware/Brave-Browser/Default/Cookies", "Library/Caches/BraveSoftware/Brave-Browser-Beta/Default/Cache/data_0"]),
        // Design
        PathsCase(
            id: "adobe.media-cache",
            match: ["Library/Application Support/Adobe/Common/Media Cache Files/clip.cfa", "Library/Application Support/Adobe/Common/Media Cache/db"],
            expected: ["Library/Application Support/Adobe/Common/Media Cache Files", "Library/Application Support/Adobe/Common/Media Cache"],
            nonMatch: ["Library/Application Support/Adobe/Common/Team Projects Cache/project", "Library/Application Support/Adobe/Premiere Pro/prefs"]),
        // System
        PathsCase(
            id: "system.user-logs",
            match: ["Library/Logs/DiagnosticReports/app.ips", "Library/Logs/ExampleApp/app.log"],
            expected: ["Library/Logs/DiagnosticReports", "Library/Logs/ExampleApp"],
            nonMatch: ["Library/LogsArchive/app.log", "Library/Logs/.hidden", "Library/Logs/Fluff/actions.jsonl"]),
        PathsCase(
            id: "system.trash",
            match: [".Trash/old.dmg"],
            expected: [".Trash/old.dmg"],
            nonMatch: [".Trash/.DS_Store", "Trashed/old.dmg"]),
        PathsCase(
            id: "macos.aerial-videos",
            match: ["Library/Application Support/com.apple.wallpaper/aerials/videos/00000000-0000-0000-0000-000000000001.mov"],
            expected: ["Library/Application Support/com.apple.wallpaper/aerials/videos/00000000-0000-0000-0000-000000000001.mov"],
            nonMatch: [
                "Library/Application Support/com.apple.wallpaper/aerials/manifest/entries.json",
                "Library/Application Support/com.apple.wallpaper/aerials/thumbnails/00000000-0000-0000-0000-000000000001.png",
                "Library/Application Support/com.apple.wallpaper/Store/Index.plist",
            ]),
    ]

    /// Docker rules and the `docker system df` row each one reads.
    static let dockerCases: [(id: String, type: String)] = [
        ("docker.unused-images", "Images"),
        ("docker.stopped-containers", "Containers"),
        ("docker.unused-volumes", "Local Volumes"),
    ]

    private func rule(_ id: String) throws -> Rule {
        try #require(try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory).rule(id: id))
    }

    private func evaluate(_ rule: Rule, tree: SizeTree, runner: FakeRunner = FakeRunner([:])) async throws -> RuleEvaluation {
        let engine = RuleEngine(catalog: try RuleCatalog(rules: [rule]), home: home, sizer: EmptySizer(), runner: runner)
        return await engine.evaluate(tree)
    }

    private func tree(_ paths: [String], each bytes: Int64) -> SizeTree {
        TreeBuilder.tree(home: home, sizes: Dictionary(uniqueKeysWithValues: paths.map { ($0, bytes) }))
    }

    // MARK: coverage

    @Test func everyRuleOfThisCatalogHasACase() throws {
        let catalog = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory)
        let ids = Self.pathsCases.map(\.id) + Self.dockerCases.map(\.id)
        #expect(Set(ids).count == ids.count)
        for id in ids {
            #expect(catalog.rule(id: id) != nil, "\(id) is not in the catalog")
        }
        let categories: Set<RuleCategory> = [.ai, .containers, .apps, .browsers, .design, .cloud, .system]
        let untested = catalog.rules.filter { categories.contains($0.category) && !ids.contains($0.id) && $0.id != "docker.build-cache" && $0.detect.kind != .downloads }
        #expect(untested.isEmpty, "rules without a fixture: \(untested.map(\.id))")
    }

    /// Every location a bundled paths rule names must pass the guard the app ships with, in a
    /// home that has the protected folders. A rule the guard always refuses is a dead rule.
    @Test func everyBundledPathsRuleIsAllowedByTheStandardGuard() throws {
        let catalog = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory)
        let fake = try FakeHome()
        for entry in GuardDenylist.standard.subtrees {
            try fake.dir(fake.h(entry))
        }
        var checked = 0
        for rule in catalog.rules where rule.detect.kind == .paths {
            for text in rule.detect.paths ?? [] {
                let pattern = try #require(PathPattern(text), "\(rule.id): \(text)")
                let names = pattern.components.map { $0.replacingOccurrences(of: "*", with: "sample").replacingOccurrences(of: "?", with: "s") }
                for (component, name) in zip(pattern.components, names) {
                    #expect(PathPattern.matches(component, name), "\(rule.id): cannot build a sample for \(component)")
                }
                let path = try fake.dir(fake.h(names.joined(separator: "/")))
                let decision = fake.decide(path, rule, kind: .directory)
                #expect(decision.reason == nil, "\(rule.id): \(text) is refused as \(String(describing: decision.reason))")
                checked += 1
            }
        }
        #expect(checked > 30)
    }

    @Test func ownLogAndDataAreProtected() throws {
        let fake = try FakeHome()
        let logs = try rule("system.user-logs")
        let own = fake.decide(try fake.dir(fake.h("Library/Logs/Fluff")), logs, kind: .directory)
        #expect(own.reason == .denylisted)
        let other = fake.decide(try fake.dir(fake.h("Library/Logs/ExampleApp")), logs, kind: .directory)
        #expect(other.reason == nil)
        #expect(ProtectedPaths.homeRelative.count == GuardDenylist.userData.count)
    }

    @Test func homebrewCacheIsAPlainDeleteAndTheSheetIsHonestAboutCommands() throws {
        let brew = try rule("homebrew.cache")
        #expect(brew.remove.kind == .delete)
        #expect(CleanUpText.scopeNote(hasCommand: true).contains("its tool decides"))
        #expect(CleanUpText.scopeNote(hasCommand: false) == "Only what is listed here is touched.")
    }

    @Test func browserRulesStayInCacheFolders() throws {
        let catalog = try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory)
        for rule in catalog.rules where rule.category == .browsers {
            for path in rule.detect.paths ?? [] {
                #expect(path.contains("Cache"), "\(rule.id): \(path)")
                for word in ["Cookies", "History", "Sessions", "Local Storage", "Extensions"] {
                    #expect(!path.contains(word), "\(rule.id): \(path)")
                }
            }
        }
    }

    // MARK: paths rules

    @Test(arguments: pathsCases)
    func pathsRuleMatches(_ fixture: PathsCase) async throws {
        let rule = try rule(fixture.id)
        let size = try #require(rule.minSize.flatMap(ByteSize.parse))
        let result = try await evaluate(rule, tree: tree(fixture.match + fixture.nonMatch, each: size))
        let finding = try #require(result.findings.first)
        let expected = fixture.expected.map { home.appendingPathComponent($0).path }
        #expect(Set(finding.items.map(\.url.path)) == Set(expected))
        #expect(finding.bytes == size * Int64(fixture.match.count))
        #expect(finding.preselected == (rule.tier == .safe))
    }

    @Test(arguments: pathsCases)
    func pathsRuleDoesNotMatchNeighbours(_ fixture: PathsCase) async throws {
        let rule = try rule(fixture.id)
        let size = try #require(rule.minSize.flatMap(ByteSize.parse))
        let result = try await evaluate(rule, tree: tree(fixture.nonMatch, each: size * 10))
        #expect(result.findings.isEmpty)
    }

    @Test(arguments: pathsCases)
    func pathsRuleIgnoresSmallFindings(_ fixture: PathsCase) async throws {
        let rule = try rule(fixture.id)
        let size = try #require(rule.minSize.flatMap(ByteSize.parse))
        let result = try await evaluate(rule, tree: tree([fixture.match[0]], each: size - 1))
        #expect(result.findings.isEmpty)
    }

    // MARK: docker rules

    static let dockerCommand = ["docker", "system", "df", "--format", "json"]

    private func docker(_ stdout: String) -> FakeRunner {
        FakeRunner([Self.dockerCommand: .output(CommandOutput(exitCode: 0, stdout: stdout))])
    }

    @Test(arguments: dockerCases.map(\.id))
    func dockerRuleMatches(_ id: String) async throws {
        let output = """
            {"Active":"1","Reclaimable":"2GB (40%)","Size":"5GB","TotalCount":"4","Type":"Images"}
            {"Active":"0","Reclaimable":"3GB (100%)","Size":"3GB","TotalCount":"7","Type":"Containers"}
            {"Active":"1","Reclaimable":"4GB (50%)","Size":"8GB","TotalCount":"3","Type":"Local Volumes"}
            {"Active":"0","Reclaimable":"9GB","Size":"9GB","TotalCount":"9","Type":"Build Cache"}
            """
        let expected: [String: Int64] = [
            "docker.unused-images": 2_000_000_000,
            "docker.stopped-containers": 3_000_000_000,
            "docker.unused-volumes": 4_000_000_000,
        ]
        let rule = try rule(id)
        #expect(rule.remove.command?.first == "docker")
        let result = try await evaluate(rule, tree: TreeBuilder.tree(home: home, sizes: [:]), runner: docker(output))
        let finding = try #require(result.findings.first)
        #expect(finding.bytes == expected[id])
        #expect(finding.items.isEmpty)
        #expect(!finding.preselected)
    }

    @Test(arguments: dockerCases.map(\.id))
    func dockerRuleDoesNotMatchWhenNothingIsReclaimable(_ id: String) async throws {
        let output = """
            {"Active":"1","Reclaimable":"0B (0%)","Size":"5GB","TotalCount":"4","Type":"Images"}
            {"Active":"7","Reclaimable":"0B (0%)","Size":"3GB","TotalCount":"7","Type":"Containers"}
            {"Active":"3","Reclaimable":"0B (0%)","Size":"8GB","TotalCount":"3","Type":"Local Volumes"}
            {"Active":"0","Reclaimable":"9GB","Size":"9GB","TotalCount":"9","Type":"Build Cache"}
            """
        let rule = try rule(id)
        let result = try await evaluate(rule, tree: TreeBuilder.tree(home: home, sizes: [:]), runner: docker(output))
        #expect(result.findings.isEmpty)
        #expect(result.unavailable.isEmpty)
    }

    @Test(arguments: dockerCases.map(\.id))
    func dockerRuleIsUnavailableWithoutDocker(_ id: String) async throws {
        let rule = try rule(id)
        let missing = FakeRunner([Self.dockerCommand: .error(.toolNotFound("docker"))])
        let result = try await evaluate(rule, tree: TreeBuilder.tree(home: home, sizes: [:]), runner: missing)
        #expect(result.unavailable == [UnavailableRule(rule: rule, reason: .toolMissing("docker"))])
    }
}
