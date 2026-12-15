import Foundation

@testable import FluffKit

/// A probe that answers from tables, so artifact tests need nothing on disk.
struct ArtifactFakeProbe: ArtifactProjectProbing {
    /// Absolute paths that exist.
    var existing: Set<String> = []
    /// Newest change by project path.
    var changes: [String: Date] = [:]

    func entryExists(at url: URL) -> Bool { existing.contains(url.path) }
    func entryNames(in directory: URL) -> [String] {
        existing.map { URL(fileURLWithPath: $0) }
            .filter { $0.deletingLastPathComponent().path == directory.path }
            .map(\.lastPathComponent)
    }
    func newestChange(in project: URL, skipping: Set<String>, artifacts: [ArtifactShape]) -> Date? { changes[project.path] }
}

/// A git check that answers from a table of `repository|relativePath` entries.
struct ArtifactFakeGitCheck: GitTrackedChecking {
    var tracked: Set<String> = []
    var fails = false

    func containsTrackedFiles(repository: String, relativePath: String) throws -> Bool {
        if fails { throw GitCheckError.gitNotFound }
        return tracked.contains(repository + "|" + relativePath)
    }
}

/// A made-up home with projects in it, described by tables.
struct ArtifactFixture {
    let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var sizes: [String: Int64] = [:]
    var probe = ArtifactFakeProbe()
    var git = ArtifactFakeGitCheck()
    var ignore = IgnoreList.empty

    func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    /// Adds an artifact directory of `bytes` at `path` (relative to home), with the marker file
    /// next to it and the project last changed `changedDaysAgo` days back.
    mutating func addProject(_ path: String, marker: String?, bytes: Int64 = 5_000_000, changedDaysAgo: Double? = 60) {
        sizes[path + "/content"] = bytes
        let project = home.appendingPathComponent(path).deletingLastPathComponent()
        if let marker { probe.existing.insert(project.appendingPathComponent(marker).path) }
        if let changedDaysAgo { probe.changes[project.path] = daysAgo(changedDaysAgo) }
    }

    var tree: SizeTree { TreeBuilder.tree(home: home, sizes: sizes) }

    var matcher: ArtifactMatcher { ArtifactMatcher(home: home, ignore: ignore, probe: probe, gitCheck: git) }

    func findings(_ rule: Rule, among rules: [Rule] = []) -> [Finding] {
        matcher.findings(for: rule, among: rules, in: tree, now: now)
    }

    /// Matched paths relative to home, sorted.
    func paths(_ findings: [Finding]) -> [String] {
        findings.flatMap(\.items).map { String($0.url.path.dropFirst(home.path.count + 1)) }.sorted()
    }

    static func rule(
        id: String = "test.artifact", names: [String] = ["node_modules"], markers: [String] = ["package.json"],
        staleDays: Int? = nil, tier: Tier = .review, minSize: String? = nil
    ) -> Rule {
        Rule(
            id: id, name: "Test artifact", category: .languages, tier: tier,
            detect: Detect(kind: .artifact, names: names, markers: markers, staleDays: staleDays),
            remove: Removal(kind: .trash), why: "Test.", restore: "Test.", minSize: minSize)
    }
}

/// Builds a scan tree with files directly in `~/Downloads`.
enum DownloadsFixture {
    static let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    struct Entry {
        var name: String
        var bytes: Int64 = 5_000_000
        var ageDays: Double = 90
    }

    static func tree(_ entries: [Entry]) -> SizeTree {
        let folder = home.appendingPathComponent("Downloads", isDirectory: true)
        let children = entries.map {
            TreeBuilder.file(folder.appendingPathComponent($0.name), bytes: $0.bytes, modified: daysAgo($0.ageDays))
        }
        let total = entries.reduce(0) { $0 + $1.bytes }
        return TreeBuilder.tree(TreeBuilder.dir(home, bytes: total, [TreeBuilder.dir(folder, bytes: total, children)]))
    }

    static func rule(
        extensions: [String] = ["dmg", "pkg"], minAgeDays: Int? = nil, tier: Tier = .review, minSize: String? = nil
    ) -> Rule {
        Rule(
            id: "test.downloads", name: "Test downloads", category: .system, tier: tier,
            detect: Detect(kind: .downloads, extensions: extensions, minAgeDays: minAgeDays),
            remove: Removal(kind: .trash), why: "Test.", restore: "Test.", minSize: minSize)
    }

    static func matcher(home: URL = home, ignore: IgnoreList = .empty, sizer: any PathSizing = EmptySizer(), added: Date? = nil)
        -> DownloadsMatcher
    {
        DownloadsMatcher(home: home, ignore: ignore, sizer: sizer, addedDate: { _ in added })
    }
}
