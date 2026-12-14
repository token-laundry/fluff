import Foundation
import Testing

@testable import FluffKit

/// Everything here runs against a fake home inside a temporary directory, with a fake Trash
/// and a fake command runner.
@Suite struct ExecutorFactoryTests {
    private func executor(_ f: ExecutorFixture, inputs: ExecutorInputsLoader? = nil, runner: FakeRunner = FakeRunner()) -> Executor {
        ExecutorFactory.executor(
            home: URL(fileURLWithPath: f.home.home),
            inputs: inputs,
            runningApps: { [] },
            gitCheck: FakeGit(),
            trash: f.trash,
            runner: runner,
            capacity: ExecutorFakeCapacity([100])
        )
    }

    @Test func defaultsUseTheBundledCatalogAndLogBelowHome() async throws {
        let f = try ExecutorFixture()
        let cache = try f.home.file(f.home.h("Library/Caches/go-build/ab/object"))
        let rule = try #require(try RuleCatalog.bundled().rule(id: "go.build-cache"))
        let plan = CleanPlan(actions: [f.action(f.home.h("Library/Caches/go-build"), rule, method: .delete)])

        let report = await executor(f).run(plan, dryRun: true)

        #expect(report.results.map(\.outcome) == [.done])
        #expect(f.exists(cache), "a dry run removes nothing")
        let log = ActionLog(fileURL: ActionLog.defaultFileURL(home: URL(fileURLWithPath: f.home.home)))
        #expect(log.fileURL.path.hasPrefix(f.home.home + "/Library/Logs/Fluff/"))
        #expect(try log.entries().map(\.result) == [.planned])
    }

    @Test func defaultInputsHonourTheIgnoreListOfHome() async throws {
        let f = try ExecutorFixture()
        try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let home = URL(fileURLWithPath: f.home.home)
        try IgnoreListStore(home: home).addRule("go.build-cache")
        let rule = try #require(try RuleCatalog.bundled().rule(id: "go.build-cache"))
        let plan = CleanPlan(actions: [f.action(f.home.h("Library/Caches/go-build"), rule, method: .delete)])

        let report = await executor(f).run(plan, dryRun: true)

        #expect(report.results.map(\.outcome) == [.refused(.denylisted)])
    }

    @Test func aBrokenIgnoreListRefusesEverything() async throws {
        let f = try ExecutorFixture()
        let cache = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let home = URL(fileURLWithPath: f.home.home)
        let ignoreFile = IgnoreList.defaultLocation(home: home)
        try FileManager.default.createDirectory(at: ignoreFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: ignoreFile)
        let rule = try #require(try RuleCatalog.bundled().rule(id: "go.build-cache"))
        let plan = CleanPlan(actions: [f.action(f.home.h("Library/Caches/go-build"), rule, method: .delete)])

        let report = await executor(f).run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [.refused(.catalogUnavailable)])
        #expect(f.exists(cache))
    }

    @Test func removesInsideHomeAndRefusesOutside() async throws {
        let f = try ExecutorFixture()
        let cache = try f.home.file(f.home.h("Library/Caches/go-build/object"))
        let outside = try f.home.file(f.home.o("Library/Caches/go-build/object"))
        let model = try f.home.file(f.home.h("Models/weights"))
        let plan = CleanPlan(actions: [
            f.action(cache, ExecutorRules.delete),
            f.action(outside, ExecutorRules.delete),
            f.action(model, ExecutorRules.trash),
        ])
        let inputs: ExecutorInputsLoader = { ExecutorInputs(rules: ExecutorRules.all, ignoreList: .empty) }

        let report = await executor(f, inputs: inputs).run(plan, dryRun: false)

        #expect(report.results.map(\.outcome) == [.done, .refused(.outsideHome), .done])
        #expect(!f.exists(cache))
        #expect(f.exists(outside))
        #expect(f.trash.calls.count == 1)
    }

    @Test func standardGuardRefusesDataOfARunningApp() throws {
        let f = try ExecutorFixture()
        let path = try f.home.dir(f.home.h("Library/Caches/com.example.editor"))
        let rule = Rules.paths("~/Library/Caches/com.example.editor")
        let target = GuardTarget(path: path, inode: f.home.inode(path))
        let home = URL(fileURLWithPath: f.home.home)

        let running = ExecutorFactory.standardGuard(
            home: home, runningApps: { [RunningApp(bundleID: "com.example.editor", name: "Editor")] }, gitCheck: FakeGit())
        let idle = ExecutorFactory.standardGuard(home: home, runningApps: { [] }, gitCheck: FakeGit())

        #expect(running.check(target, rule: rule).reason == .owningAppRunning)
        #expect(idle.check(target, rule: rule).isAllowed)
    }

    @Test func systemRunningAppsCanBeListed() throws {
        // Only reads the list. What is in it depends on the machine.
        #expect(throws: Never.self) { _ = try SystemRunningApps.provider() }
    }
}

@Suite struct IgnoreListStoreTests {
    private func store() throws -> IgnoreListStore {
        IgnoreListStore(home: try RuleFixtures.makeTempHome())
    }

    @Test func addsARuleAndKeepsWhatWasThere() throws {
        let store = try store()
        #expect(try store.load() == .empty)

        try store.addRule("go.build-cache")
        try store.addRule("npm.cache")
        try store.addRule("go.build-cache")

        #expect(try store.load().rules == ["go.build-cache", "npm.cache"])
        #expect(try IgnoreList.load(from: store.fileURL).rules == ["go.build-cache", "npm.cache"])
    }

    @Test func keepsIgnoredPaths() throws {
        let store = try store()
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{ "paths": ["~/Library/Caches/keep"] }"#.utf8).write(to: store.fileURL)

        let list = try store.addRule("npm.cache")

        #expect(list == IgnoreList(rules: ["npm.cache"], paths: ["~/Library/Caches/keep"]))
        #expect(try store.load() == list)
    }

    @Test func neverOverwritesAFileItCannotRead() throws {
        let store = try store()
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let broken = Data("{ not json".utf8)
        try broken.write(to: store.fileURL)

        #expect(throws: (any Error).self) { try store.addRule("npm.cache") }
        #expect(try Data(contentsOf: store.fileURL) == broken)
    }
}

@Suite struct BundledRuleMatcherTests {
    private func emptyTree(_ home: URL) -> SizeTree {
        SizeTree(
            root: SizeNode(url: home, isDirectory: true, bytes: 0, inode: 1, modified: nil, children: []),
            skipped: [], scannedAt: Date()
        )
    }

    @Test func readsTheIgnoreListOnEveryPass() async throws {
        let home = try RuleFixtures.makeTempHome()
        try RuleFixtures.writeFile("Library/Caches/test/data", bytes: 4096, in: home)
        let store = IgnoreListStore(home: home)
        let catalog = try RuleCatalog(rules: [RuleFixtures.pathsRule()])
        let matcher = BundledRuleMatcher(home: home, ignoreStore: store, catalog: { catalog })

        #expect(try await matcher.findings(in: emptyTree(home)).map(\.id) == ["test.cache"])

        try store.addRule("test.cache")
        #expect(try await matcher.findings(in: emptyTree(home)).isEmpty)
    }

    @Test func throwsWhenTheIgnoreListCannotBeRead() async throws {
        let home = try RuleFixtures.makeTempHome()
        let store = IgnoreListStore(home: home)
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: store.fileURL)
        let catalog = try RuleCatalog(rules: [RuleFixtures.pathsRule()])
        let matcher = BundledRuleMatcher(home: home, ignoreStore: store, catalog: { catalog })

        await #expect(throws: (any Error).self) { try await matcher.findings(in: emptyTree(home)) }
    }
}
