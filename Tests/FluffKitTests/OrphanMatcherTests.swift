import Foundation
import Testing

@testable import FluffKit

/// A temporary home with a `Library`, and an injected list of installed and running apps.
/// Nothing here deletes anything, and the machine's own apps are never read.
struct OrphanFixture {
    static let day: TimeInterval = 86_400

    let home: URL
    /// Fixture files are written now, so the matcher's clock runs 60 days ahead to make them old.
    let now = Date().addingTimeInterval(60 * day)

    init() throws {
        home = try RuleFixtures.makeTempHome()
    }

    @discardableResult
    func data(_ folder: String, _ name: String, file: String? = "data.bin") throws -> URL {
        let relative = "Library/\(folder)/\(name)" + (file.map { "/\($0)" } ?? "")
        try RuleFixtures.writeFile(relative, bytes: 8192, in: home)
        return home.appendingPathComponent("Library/\(folder)/\(name)")
    }

    func touch(_ url: URL, daysAgo: Double) throws {
        let date = now.addingTimeInterval(-daysAgo * Self.day)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    func matcher(
        installed: OrphanInstalledApps? = OrphanInstalledApps(bundleIDs: ["org.present.app"]),
        running: Result<[RunningApp], CommandRunnerError> = .success([]),
        ignore: IgnoreList = .empty
    ) -> OrphanMatcher {
        let now = now
        return OrphanMatcher(
            home: home, ignore: ignore, sizer: FileSystemPathSizer(), runner: FakeRunner([:]),
            sources: OrphanSources(installedApps: { _ in installed }, runningApps: { try running.get() }, now: { now }))
    }

    /// The decision for one name: nil when it is reported as an orphan.
    func decision(_ folder: String, _ name: String, _ matcher: OrphanMatcher) async throws -> OrphanSkipReason? {
        let candidates = try #require(await matcher.candidates())
        let candidate = try #require(candidates.first { $0.url.path.hasSuffix("/Library/\(folder)/\(name)") })
        #expect((candidate.item == nil) == (candidate.skipped != nil))
        return candidate.skipped
    }

    static func rule(tier: Tier = .review, remove: RemovalMethod = .trash, minSize: String? = nil) -> Rule {
        Rule(
            id: "test.orphans", name: "Test orphans", category: .leftovers, tier: tier,
            detect: Detect(kind: .orphan), remove: Removal(kind: remove), why: "Test.", restore: "Test.", minSize: minSize)
    }

    /// Every path below `root`, to prove a run changed nothing.
    static func listing(_ root: URL) -> [String] {
        (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).sorted()
    }

    static let emptyTree = TreeBuilder.tree(TreeBuilder.dir(URL(fileURLWithPath: "/nowhere"), bytes: 0))
}

@Suite struct OrphanMatcherTests {
    // MARK: matches

    @Test func reportsLeftoversInEveryLibraryFolder() async throws {
        let f = try OrphanFixture()
        let names: [(String, String, String?)] = [
            ("Application Support", "com.gone.app", "data.bin"),
            ("Caches", "com.gone.app", "data.bin"),
            ("Containers", "com.gone.app", "data.bin"),
            ("Group Containers", "group.com.gone.app", "data.bin"),
            ("Group Containers", "ABCDE12345.com.gone.app", "data.bin"),
            ("Preferences", "com.gone.app.plist", nil),
            ("Logs", "com.gone.app", "data.bin"),
            ("Saved Application State", "com.gone.app.savedState", "data.bin"),
            ("HTTPStorages", "com.gone.app", "data.bin"),
            ("HTTPStorages", "com.gone.app.binarycookies", nil),
            ("WebKit", "com.gone.app", "data.bin"),
        ]
        #expect(Set(names.map(\.0)) == Set(OrphanMatcher.libraryFolders))
        for (folder, name, file) in names { try f.data(folder, name, file: file) }
        let before = OrphanFixture.listing(f.home)

        let finding = try #require(await f.matcher().finding(for: OrphanFixture.rule(), tree: OrphanFixture.emptyTree))
        #expect(finding.items.count == names.count)
        #expect(finding.bytes == finding.items.reduce(0) { $0 + $1.bytes })
        #expect(finding.items.allSatisfy { $0.bytes > 0 && $0.inode != nil })
        #expect(finding.preselected == false)
        #expect(finding.rule.tier == .review)
        #expect(finding.rule.remove.kind == .trash)
        // Every item is a direct child of a searched folder, which is what the guard allows for orphans.
        for item in finding.items {
            let parent = item.url.deletingLastPathComponent()
            #expect(OrphanMatcher.libraryFolders.contains(parent.lastPathComponent))
            #expect(parent.deletingLastPathComponent().lastPathComponent == "Library")
        }
        #expect(OrphanFixture.listing(f.home) == before)
    }

    @Test func ignoresFoldersOutsideTheList() async throws {
        let f = try OrphanFixture()
        try RuleFixtures.writeFile("Library/Fonts/com.gone.app/data.bin", bytes: 8192, in: f.home)
        try RuleFixtures.writeFile("Library/com.gone.app/data.bin", bytes: 8192, in: f.home)
        try RuleFixtures.writeFile("Library/Caches/Vendor/com.gone.app/data.bin", bytes: 8192, in: f.home)
        #expect(await f.matcher().finding(for: OrphanFixture.rule(), tree: OrphanFixture.emptyTree) == nil)
    }

    // MARK: skip rules

    @Test func skipsAppleData() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "com.apple.Safari")
        try f.data("Containers", "COM.APPLE.mail")
        try f.data("Group Containers", "group.com.apple.notes")
        try f.data("Preferences", "com.apple.finder.plist", file: nil)
        try f.data("Preferences", "group.com.apple.mail.plist", file: nil)
        try f.data("Preferences", "org.cups.PrintingPrefs.plist", file: nil)
        let m = f.matcher()
        #expect(try await f.decision("Preferences", "group.com.apple.mail.plist", m) == .apple)
        #expect(try await f.decision("Preferences", "org.cups.PrintingPrefs.plist", m) == .apple)
        #expect(try await f.decision("Caches", "com.apple.Safari", m) == .apple)
        #expect(try await f.decision("Containers", "COM.APPLE.mail", m) == .notABundleID)
        #expect(try await f.decision("Group Containers", "group.com.apple.notes", m) == .apple)
        #expect(try await f.decision("Preferences", "com.apple.finder.plist", m) == .apple)
        #expect(await m.finding(for: OrphanFixture.rule(), tree: OrphanFixture.emptyTree) == nil)
    }

    @Test(arguments: [
        ("Application Support", "Gone App"),
        ("Application Support", "gone"),
        ("Application Support", "com.gone"),
        ("Application Support", "Gone.App.Data"),
        ("Application Support", "com.gone app.data"),
        ("Application Support", "com..gone.app"),
        ("Caches", "0A1B2C3D-0000-1111-2222-333344445555"),
        ("Caches", ".com.gone.app"),
        ("Preferences", "com.gone.app"),
        ("Preferences", "com.gone.app.plist.Ab12Cd"),
        ("Preferences", "ByHost"),
        ("Saved Application State", "com.gone.app"),
        ("Group Containers", "com.gone.app"),
        ("Group Containers", "ABCDE12345.Office"),
        ("Group Containers", "abcde12345.com.gone.app.x"),
    ])
    func skipsNamesThatAreNotBundleIDs(folder: String, name: String) async throws {
        let f = try OrphanFixture()
        try f.data(folder, name)
        #expect(try await f.decision(folder, name, f.matcher()) == .notABundleID)
    }

    @Test(arguments: [
        "org.present.app",  // the installed app itself
        "ORG.Present.App",  // letter case does not matter
        "org.present.app.helper",  // extends an installed id
        "org.present.app.ShipIt",
        "org.present.shared",  // same vendor as an installed app
    ])
    func skipsDataOfInstalledApps(name: String) async throws {
        let f = try OrphanFixture()
        try f.data("Application Support", name)
        let expected: OrphanSkipReason = name.first == "O" ? .notABundleID : .installed
        #expect(try await f.decision("Application Support", name, f.matcher()) == expected)
        #expect(await f.matcher().finding(for: OrphanFixture.rule(), tree: OrphanFixture.emptyTree) == nil)
    }

    @Test func skipsDataOfInstalledHelpersAndParents() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "net.tool.suite")
        try f.data("Preferences", "io.maker.editor.plist", file: nil)
        try f.data("Saved Application State", "io.maker.editor.savedState")
        try f.data("HTTPStorages", "io.maker.editor.binarycookies", file: nil)
        try f.data("Group Containers", "group.io.maker.editor")
        let m = f.matcher(installed: OrphanInstalledApps(bundleIDs: ["net.tool.suite.main.helper", "io.maker.editor"]))
        #expect(try await f.decision("Caches", "net.tool.suite", m) == .installed)
        #expect(try await f.decision("Preferences", "io.maker.editor.plist", m) == .installed)
        #expect(try await f.decision("Saved Application State", "io.maker.editor.savedState", m) == .installed)
        #expect(try await f.decision("HTTPStorages", "io.maker.editor.binarycookies", m) == .installed)
        #expect(try await f.decision("Group Containers", "group.io.maker.editor", m) == .installed)
    }

    @Test func skipsAnythingModifiedInTheLast30Days() async throws {
        let f = try OrphanFixture()
        let top = try f.data("Caches", "com.gone.top")
        try f.touch(top, daysAgo: 29)
        let deep = try f.data("Caches", "com.gone.deep", file: "a/b/c/recent.bin")
        try f.touch(deep.appendingPathComponent("a/b/c/recent.bin"), daysAgo: 1)
        let plist = try f.data("Preferences", "com.gone.prefs.plist", file: nil)
        try f.touch(plist, daysAgo: 3)
        let old = try f.data("Caches", "com.gone.old")
        try f.touch(old, daysAgo: 31)

        let m = f.matcher()
        #expect(try await f.decision("Caches", "com.gone.top", m) == .recentlyModified)
        #expect(try await f.decision("Caches", "com.gone.deep", m) == .recentlyModified)
        #expect(try await f.decision("Preferences", "com.gone.prefs.plist", m) == .recentlyModified)
        #expect(try await f.decision("Caches", "com.gone.old", m) == nil)
    }

    @Test func skipsDataOfRunningProcesses() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "com.gone.app")
        try f.data("Application Support", "com.gone.app.helper")
        try f.data("Group Containers", "group.com.gone.app")
        try f.data("Logs", "com.other.thing")
        let m = f.matcher(running: .success([RunningApp(bundleID: "com.gone.app", name: "Gone")]))
        #expect(try await f.decision("Caches", "com.gone.app", m) == .running)
        #expect(try await f.decision("Application Support", "com.gone.app.helper", m) == .running)
        #expect(try await f.decision("Group Containers", "group.com.gone.app", m) == .running)
        #expect(try await f.decision("Logs", "com.other.thing", m) == nil)
    }

    @Test func skipsGroupContainersOfInstalledTeams() async throws {
        let f = try OrphanFixture()
        try f.data("Group Containers", "ABCDE12345.com.gone.app")
        try f.data("Group Containers", "ZZZZZ99999.com.gone.app")
        try f.data("Group Containers", "group.com.gone.shared")
        try f.data("Group Containers", "group.com.gone.other")
        let installed = OrphanInstalledApps(
            bundleIDs: ["org.present.app"], teamIDs: ["ABCDE12345"], appGroups: ["group.com.gone.shared"])
        let m = f.matcher(installed: installed)
        #expect(try await f.decision("Group Containers", "ABCDE12345.com.gone.app", m) == .installedTeam)
        #expect(try await f.decision("Group Containers", "ZZZZZ99999.com.gone.app", m) == nil)
        #expect(try await f.decision("Group Containers", "group.com.gone.shared", m) == .installedTeam)
        #expect(try await f.decision("Group Containers", "group.com.gone.other", m) == nil)
    }

    @Test func skipsDataOfInstalledHomebrewFormulae() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "org.project.sometool")
        try f.data("Caches", "org.project.another")
        let m = f.matcher(installed: OrphanInstalledApps(bundleIDs: ["org.present.app"], formulae: ["SomeTool"]))
        #expect(try await f.decision("Caches", "org.project.sometool", m) == .homebrew)
        #expect(try await f.decision("Caches", "org.project.another", m) == nil)
    }

    @Test func skipsIgnoredPathsAndIgnoredRule() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "com.gone.app")
        try f.data("Logs", "com.gone.app")
        let m = f.matcher(ignore: IgnoreList(rules: [], paths: ["~/Library/Caches/com.gone.app"]))
        #expect(try await f.decision("Caches", "com.gone.app", m) == .ignored)
        #expect(try await f.decision("Logs", "com.gone.app", m) == nil)
    }

    @Test func skipsSymlinksAndEmptyEntries() async throws {
        let f = try OrphanFixture()
        let target = try f.data("Application Support", "Kept Data")
        let caches = f.home.appendingPathComponent("Library/Caches")
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: caches.appendingPathComponent("com.gone.link"), withDestinationURL: target)
        try RuleFixtures.writeFile("Library/Preferences/com.gone.empty.plist", bytes: 0, in: f.home)
        let m = f.matcher()
        #expect(try await f.decision("Caches", "com.gone.link", m) == .unreadable)
        #expect(try await f.decision("Preferences", "com.gone.empty.plist", m) == .unreadable)
    }

    // MARK: no confidence, no findings

    @Test func reportsNothingWithoutAnInstalledAppList() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "com.gone.app")
        let m = f.matcher(installed: nil)
        #expect(await m.candidates() == nil)
        #expect(await m.finding(for: OrphanFixture.rule(), tree: OrphanFixture.emptyTree) == nil)
    }

    @Test func reportsNothingWhenRunningProcessesCannotBeListed() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "com.gone.app")
        let m = f.matcher(running: .failure(.launchFailed("no process list")))
        #expect(await m.candidates() == nil)
        #expect(await m.finding(for: OrphanFixture.rule(), tree: OrphanFixture.emptyTree) == nil)
    }

    // MARK: tier

    @Test func onlyReviewTierWithTrashEverProducesAFinding() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "com.gone.app")
        let m = f.matcher()
        for (tier, remove) in [(Tier.safe, RemovalMethod.trash), (.manual, .trash), (.review, .delete), (.safe, .delete)] {
            let rule = OrphanFixture.rule(tier: tier, remove: remove)
            #expect(await m.finding(for: rule, tree: OrphanFixture.emptyTree) == nil)
            #expect(RuleValidator.issues(for: rule) == [.orphanNeedsReviewAndTrash])
        }
        #expect(RuleValidator.issues(for: OrphanFixture.rule()).isEmpty)
        #expect(await m.finding(for: OrphanFixture.rule(), tree: OrphanFixture.emptyTree) != nil)
        #expect(await m.finding(for: OrphanFixture.rule(minSize: "1GB"), tree: OrphanFixture.emptyTree) == nil)
        #expect(await m.finding(for: RuleFixtures.pathsRule(), tree: OrphanFixture.emptyTree) == nil)
    }

    // MARK: catalog rule through the engine

    @Test func catalogRuleMatchesAndIsNeverPreselected() async throws {
        let rule = try #require(try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory).rule(id: "leftovers.orphaned-app-data"))
        #expect(RuleValidator.issues(for: rule).isEmpty)
        #expect(rule.tier == .review)
        #expect(rule.remove.kind == .trash)
        #expect(rule.category == .leftovers)

        let f = try OrphanFixture()
        try f.data("Application Support", "com.gone.app")
        try f.data("Application Support", "org.present.app")
        let matcher = f.matcher()
        var engine = RuleEngine(
            catalog: try RuleCatalog(rules: [rule]), home: f.home, sizer: FileSystemPathSizer(), runner: FakeRunner([:]))
        engine.orphanSources = matcher.sources
        let findings = try await engine.findings(in: OrphanFixture.emptyTree)
        #expect(findings.count == 1)
        #expect(findings.first?.items.map(\.url.lastPathComponent) == ["com.gone.app"])
        #expect(findings.first?.preselected == false)
    }

    @Test func catalogRuleDoesNotMatchWhenEverythingBelongsToAnInstalledApp() async throws {
        let rule = try #require(try RuleCatalog.load(from: RuleFixtures.repoRulesDirectory).rule(id: "leftovers.orphaned-app-data"))
        let f = try OrphanFixture()
        try f.data("Application Support", "org.present.app")
        try f.data("Caches", "com.apple.Safari")
        try f.data("Logs", "Present")
        var engine = RuleEngine(
            catalog: try RuleCatalog(rules: [rule]), home: f.home, sizer: FileSystemPathSizer(), runner: FakeRunner([:]))
        engine.orphanSources = f.matcher().sources
        #expect(try await engine.findings(in: OrphanFixture.emptyTree).isEmpty)

        engine = RuleEngine(
            catalog: try RuleCatalog(rules: [rule]), ignore: IgnoreList(rules: [rule.id], paths: []), home: f.home,
            sizer: FileSystemPathSizer(), runner: FakeRunner([:]))
        engine.orphanSources = f.matcher().sources
        try f.data("Caches", "com.gone.app")
        #expect(try await engine.findings(in: OrphanFixture.emptyTree).isEmpty)
    }
}

@Suite struct OrphanAppScannerTests {
    static func bundle(_ relative: String, id: String, in root: URL) throws {
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
        let url = root.appendingPathComponent(relative).appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try plist.write(to: url)
    }

    static func spotlight(_ lines: [(String, String)]) -> FakeRunner {
        let text = lines.map { "\($0.0)   kMDItemCFBundleIdentifier = \($0.1)" }.joined(separator: "\n")
        return FakeRunner([OrphanAppScanner.spotlightCommand.commandLine: .output(CommandOutput(exitCode: 0, stdout: text))])
    }

    static let noSpotlight = FakeRunner([:])

    func applications() throws -> URL {
        let root = try RuleFixtures.makeTempHome().appendingPathComponent("Applications", isDirectory: true)
        try Self.bundle("Editor.app", id: "io.maker.editor", in: root)
        try Self.bundle("Editor.app/Contents/Library/LoginItems/Launcher.app", id: "io.maker.editor.launcher", in: root)
        try Self.bundle("Editor.app/Contents/PlugIns/Share.appex", id: "io.maker.editor.share", in: root)
        try Self.bundle("Editor.app/Contents/Frameworks/Engine.framework/Helpers/Render.app", id: "io.maker.render", in: root)
        try Self.bundle("Utilities/Vendor/Tool.app", id: "net.tool.suite", in: root)
        return root
    }

    @Test func scanFindsAppsInSubfoldersWithHelpersAndExtensions() async throws {
        let root = try applications()
        let user = try RuleFixtures.makeTempHome()
        try Self.bundle("Mine.app", id: "dev.example.mine", in: user)
        let cellar = try RuleFixtures.makeTempHome()
        try FileManager.default.createDirectory(at: cellar.appendingPathComponent("sometool"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cellar.appendingPathComponent("python@3.12"), withIntermediateDirectories: true)
        let missing = user.appendingPathComponent("Missing")

        let scanner = OrphanAppScanner(requiredRoots: [root], optionalRoots: [user, missing], cellars: [cellar, missing])
        let apps = try #require(await scanner.installedApps(runner: Self.noSpotlight))
        #expect(apps.bundleIDs == [
            "io.maker.editor", "io.maker.editor.launcher", "io.maker.editor.share", "io.maker.render",
            "net.tool.suite", "dev.example.mine",
        ])
        #expect(apps.formulae == ["sometool", "python"])
        #expect(apps.mayOwn("dev.example.other"))
        #expect(!apps.mayOwn("com.gone.app"))
    }

    @Test func spotlightAddsAppsInstalledElsewhere() async throws {
        let root = try applications()
        let elsewhere = try RuleFixtures.makeTempHome()
        try Self.bundle("Portable.app", id: "org.portable.app", in: elsewhere)
        try Self.bundle("Portable.app/Contents/Helpers/Agent.app", id: "org.portable.agent", in: elsewhere)
        let runner = Self.spotlight([
            (elsewhere.appendingPathComponent("Portable.app").path, "org.portable.app"),
            ("/Library/Somewhere/With   Spaces.bundle", "com.vendor.plugin"),
            ("/Library/Nothing.bundle", "(null)"),
        ])
        let apps = try #require(await OrphanAppScanner(requiredRoots: [root]).installedApps(runner: runner))
        #expect(apps.bundleIDs.isSuperset(of: ["org.portable.app", "org.portable.agent", "com.vendor.plugin", "io.maker.editor"]))
        #expect(!apps.bundleIDs.contains("(null)"))
        #expect(runner.calls == [["/usr/bin/mdfind", "-attr", "kMDItemCFBundleIdentifier", "kMDItemCFBundleIdentifier == '*'"]])
    }

    @Test func oneWorkingSourceIsEnough() async throws {
        let root = try applications()
        let missing = root.appendingPathComponent("Missing")
        let runner = Self.spotlight([("/Somewhere/Portable.app", "org.portable.app")])
        #expect(await OrphanAppScanner(requiredRoots: [root]).installedApps(runner: Self.noSpotlight) != nil)
        #expect(await OrphanAppScanner(requiredRoots: [missing]).installedApps(runner: runner)?.bundleIDs == ["org.portable.app"])
    }

    @Test func noListWhenSpotlightAndTheScanBothFail() async throws {
        let missing = try RuleFixtures.makeTempHome().appendingPathComponent("Missing")
        let failures: [FakeRunner] = [
            Self.noSpotlight,
            FakeRunner(exitCode: 1, stdout: "/A.app   kMDItemCFBundleIdentifier = com.a.b"),
            FakeRunner(exitCode: 0, stdout: ""),
            FakeRunner([:], otherwise: .error(.timedOut)),
        ]
        for runner in failures {
            #expect(await OrphanAppScanner(requiredRoots: [missing]).installedApps(runner: runner) == nil)
        }
        // An empty but readable folder with no Spotlight knows no app at all, which is not a usable list.
        let empty = try RuleFixtures.makeTempHome()
        #expect(await OrphanAppScanner(requiredRoots: [empty]).installedApps(runner: Self.noSpotlight) == nil)
    }

    @Test func matcherReportsNothingWhenTheScannerHasNoList() async throws {
        let f = try OrphanFixture()
        try f.data("Caches", "com.gone.app")
        let scanner = OrphanAppScanner(requiredRoots: [f.home.appendingPathComponent("Missing")])
        let matcher = OrphanMatcher(
            home: f.home, sizer: FileSystemPathSizer(), runner: Self.noSpotlight,
            sources: OrphanSources(installedApps: { await scanner.installedApps(runner: $0) }, runningApps: { [] }, now: { f.now }))
        #expect(await matcher.finding(for: OrphanFixture.rule(), tree: OrphanFixture.emptyTree) == nil)
    }
}

/// Lists what the matcher would flag on this machine. Reads only, changes nothing.
///
///     FLUFF_ORPHAN_DRY_RUN=1 swift test --filter OrphanDryListing
///
/// Add `FLUFF_ORPHAN_DRY_RUN_ALL=1` to also print the skipped names with the reason.
@Suite struct OrphanDryListing {
    static let environment = ProcessInfo.processInfo.environment

    @Test(.enabled(if: environment["FLUFF_ORPHAN_DRY_RUN"] == "1"))
    func listOrphansOnThisMachine() async throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let candidates = await OrphanMatcher(home: home).candidates() else {
            print("orphan dry run: installed apps or running processes could not be listed, nothing is reported")
            return
        }
        func display(_ url: URL) -> String { "~" + url.path.dropFirst(home.path.count) }
        let orphans = candidates.filter { $0.skipped == nil }.sorted { ($0.item?.bytes ?? 0) > ($1.item?.bytes ?? 0) }
        print("orphan dry run: \(orphans.count) of \(candidates.count) names would be flagged")
        for orphan in orphans {
            print("  \(ByteFormat.string(orphan.item?.bytes ?? 0))\t\(display(orphan.url))")
        }
        if Self.environment["FLUFF_ORPHAN_DRY_RUN_ALL"] == "1" {
            for candidate in candidates {
                if let reason = candidate.skipped { print("  skipped \(reason.rawValue)\t\(display(candidate.url))") }
            }
        }
    }
}
