import Foundation
import Testing

@testable import FluffKit

@Suite struct DownloadsMatcherTests {
    typealias Entry = DownloadsFixture.Entry
    let now = DownloadsFixture.now

    private func names(_ finding: Finding?) -> [String] {
        (finding?.items ?? []).map(\.url.lastPathComponent).sorted()
    }

    @Test func oldFilesWithListedExtensionsMatch() async {
        let tree = DownloadsFixture.tree([
            Entry(name: "Tool.dmg", bytes: 8_000_000, ageDays: 90),
            Entry(name: "Setup.PKG", bytes: 2_000_000, ageDays: 45),
            Entry(name: "notes.txt", ageDays: 400),
            Entry(name: "dmg", ageDays: 400),
            Entry(name: "archive.dmg.zip", ageDays: 400),
        ])
        let finding = await DownloadsFixture.matcher().finding(for: DownloadsFixture.rule(), in: tree, now: now)

        #expect(names(finding) == ["Setup.PKG", "Tool.dmg"])
        #expect(finding?.bytes == 10_000_000)
        #expect(finding?.items.first?.url.lastPathComponent == "Tool.dmg")
        #expect(finding?.lastUsed == DownloadsFixture.daysAgo(45))
        #expect(finding?.preselected == false)
    }

    @Test func recentFilesDoNotMatch() async {
        let tree = DownloadsFixture.tree([Entry(name: "Tool.dmg", ageDays: 29), Entry(name: "Other.pkg", ageDays: 1)])
        #expect(await DownloadsFixture.matcher().finding(for: DownloadsFixture.rule(), in: tree, now: now) == nil)
    }

    @Test func minAgeDaysIsSetPerRule() async {
        let tree = DownloadsFixture.tree([Entry(name: "Tool.dmg", ageDays: 10)])
        let matcher = DownloadsFixture.matcher()
        #expect(await matcher.finding(for: DownloadsFixture.rule(minAgeDays: 7), in: tree, now: now) != nil)
        #expect(await matcher.finding(for: DownloadsFixture.rule(minAgeDays: 14), in: tree, now: now) == nil)
    }

    @Test func aFileAddedRecentlyIsNotOldWhateverItsModificationTime() async {
        let tree = DownloadsFixture.tree([Entry(name: "Tool.dmg", ageDays: 700)])
        let recent = DownloadsFixture.matcher(added: DownloadsFixture.daysAgo(2))
        let longAgo = DownloadsFixture.matcher(added: DownloadsFixture.daysAgo(100))
        #expect(await recent.finding(for: DownloadsFixture.rule(), in: tree, now: now) == nil)
        #expect(await longAgo.finding(for: DownloadsFixture.rule(), in: tree, now: now)?.lastUsed == DownloadsFixture.daysAgo(100))
    }

    @Test func subfoldersAndDirectoriesAreLeftAlone() async {
        let home = DownloadsFixture.home
        let folder = home.appendingPathComponent("Downloads")
        let old = DownloadsFixture.daysAgo(90)
        let nested = TreeBuilder.file(folder.appendingPathComponent("old/Deep.dmg"), bytes: 5_000_000, modified: old)
        let tree = TreeBuilder.tree(
            TreeBuilder.dir(home, bytes: 15_000_000, [
                TreeBuilder.dir(folder, bytes: 10_000_000, [
                    TreeBuilder.dir(folder.appendingPathComponent("old"), bytes: 5_000_000, modified: old, [nested]),
                    TreeBuilder.dir(folder.appendingPathComponent("Bundle.pkg"), bytes: 5_000_000, modified: old),
                ]),
                TreeBuilder.dir(home.appendingPathComponent("work"), bytes: 5_000_000, [
                    TreeBuilder.file(home.appendingPathComponent("work/Elsewhere.dmg"), bytes: 5_000_000, modified: old)
                ]),
            ]))
        #expect(await DownloadsFixture.matcher().finding(for: DownloadsFixture.rule(), in: tree, now: now) == nil)
    }

    @Test func ignoredPathsAndMinSizeApply() async {
        let tree = DownloadsFixture.tree([Entry(name: "Keep.dmg", bytes: 4_000_000), Entry(name: "Tool.dmg", bytes: 3_000_000)])
        let ignore = IgnoreList(rules: [], paths: ["~/Downloads/Keep.dmg"])
        let matcher = DownloadsFixture.matcher(ignore: ignore)
        #expect(names(await matcher.finding(for: DownloadsFixture.rule(), in: tree, now: now)) == ["Tool.dmg"])
        #expect(await matcher.finding(for: DownloadsFixture.rule(minSize: "4MB"), in: tree, now: now) == nil)
    }

    @Test func safeTierRuleIsPreselected() async {
        let tree = DownloadsFixture.tree([Entry(name: "Tool.dmg")])
        let finding = await DownloadsFixture.matcher().finding(for: DownloadsFixture.rule(tier: .safe), in: tree, now: now)
        #expect(finding?.preselected == true)
    }

    @Test func filesTheTreeDoesNotHoldAreReadFromTheFolder() async throws {
        let home = try RuleFixtures.makeTempHome()
        let old = try RuleFixtures.writeFile("Downloads/Small.dmg", bytes: 64 * 1024, in: home)
        try RuleFixtures.writeFile("Downloads/Fresh.dmg", bytes: 64 * 1024, in: home)
        try RuleFixtures.writeFile("Downloads/Folder.dmg/inner.bin", bytes: 64 * 1024, in: home)
        try RuleFixtures.writeFile("Downloads/sub/Deep.dmg", bytes: 64 * 1024, in: home)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-90 * 86_400)], ofItemAtPath: old.path)
        let tree = TreeBuilder.tree(TreeBuilder.dir(home, bytes: 0))

        let matcher = DownloadsFixture.matcher(home: home, sizer: FileSystemPathSizer())
        let finding = await matcher.finding(for: DownloadsFixture.rule(), in: tree, now: Date())
        #expect(names(finding) == ["Small.dmg"])
        #expect((finding?.bytes ?? 0) >= 64 * 1024)
        #expect(finding?.items.first?.inode != nil)
    }

    @Test func engineUsesTheScanTimeAsNow() async throws {
        let hand = DownloadsFixture.tree([Entry(name: "Tool.dmg", ageDays: 90), Entry(name: "New.dmg", ageDays: 3)])
        let tree = SizeTree(root: hand.root, skipped: [], scannedAt: now)
        let engine = RuleEngine(
            catalog: try RuleCatalog(rules: [DownloadsFixture.rule()]), home: DownloadsFixture.home, sizer: EmptySizer(),
            runner: FakeRunner([:]))
        let findings = await engine.evaluate(tree).findings
        #expect(findings.count == 1)
        #expect(names(findings.first) == ["Tool.dmg"])
    }
}
