import Foundation

@testable import FluffKit

/// Helpers shared by the rule tests. Nothing here deletes anything. Fixture directories are created
/// under the system temporary directory and left for the system to clean up.
enum RuleFixtures {
    /// A fresh, empty directory under the temporary directory, standing in for `~`.
    static func makeTempHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fluff-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes a file of `bytes` zero bytes, creating parent directories.
    @discardableResult
    static func writeFile(_ relativePath: String, bytes: Int, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }

    /// A temp directory holding the given rule files.
    static func ruleDirectory(_ files: [String: String]) throws -> URL {
        let directory = try makeTempHome()
        for (name, contents) in files {
            try Data(contents.utf8).write(to: directory.appendingPathComponent(name))
        }
        return directory
    }

    /// A valid `paths` rule. Change what a test needs.
    static func pathsRule(
        id: String = "test.cache",
        paths: [String] = ["~/Library/Caches/test"],
        tier: Tier = .safe,
        minSize: String? = nil
    ) -> Rule {
        Rule(
            id: id,
            name: "Test cache",
            category: .apps,
            tier: tier,
            detect: Detect(kind: .paths, paths: paths),
            remove: Removal(kind: .delete),
            why: "Test.",
            restore: "Test.",
            minSize: minSize
        )
    }

    /// A valid `command` rule.
    static func commandRule(
        id: String = "test.tool",
        command: [String] = ["tool", "size"],
        sizeField: String? = nil,
        filter: [String: String]? = nil,
        minSize: String? = nil
    ) -> Rule {
        Rule(
            id: id,
            name: "Test tool",
            category: .containers,
            tier: .review,
            detect: Detect(kind: .command, command: command, sizeField: sizeField, filter: filter),
            remove: Removal(kind: .command, command: ["tool", "clean"]),
            why: "Test.",
            restore: "Test.",
            minSize: minSize
        )
    }

    /// A rule file as JSON text, for loader tests.
    static func json(_ rule: Rule) throws -> String {
        String(decoding: try JSONEncoder().encode(rule), as: UTF8.self)
    }

    /// The repository's rule directory, read straight from the source tree.
    static var repoRulesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/FluffKit/Resources/rules", isDirectory: true)
    }
}

/// Builds a `SizeTree` by hand.
struct TreeBuilder {
    static func dir(_ url: URL, bytes: Int64, modified: Date? = nil, _ children: [SizeNode] = []) -> SizeNode {
        SizeNode(url: url, isDirectory: true, bytes: bytes, inode: inode(for: url), modified: modified, children: children)
    }

    static func file(_ url: URL, bytes: Int64, modified: Date? = nil) -> SizeNode {
        SizeNode(url: url, isDirectory: false, bytes: bytes, inode: inode(for: url), modified: modified, children: [])
    }

    static func tree(_ root: SizeNode) -> SizeTree {
        SizeTree(root: root, skipped: [], scannedAt: Date(timeIntervalSince1970: 0))
    }

    /// A tree with the root at `home` holding one node per path, with directories in between.
    static func tree(home: URL, sizes: [String: Int64], modified: Date? = nil) -> SizeTree {
        final class Box {
            var bytes: Int64 = 0
            var children: [String: Box] = [:]
            var leaf = false
        }
        let root = Box()
        for (path, bytes) in sizes {
            var box = root
            box.bytes += bytes
            for component in path.split(separator: "/").map(String.init) {
                let next = box.children[component] ?? Box()
                box.children[component] = next
                next.bytes += bytes
                box = next
            }
            box.leaf = true
        }
        func build(_ box: Box, at url: URL) -> SizeNode {
            let children = box.children.map { build($0.value, at: url.appendingPathComponent($0.key)) }
                .sorted { $0.bytes > $1.bytes }
            return dir(url, bytes: box.bytes, modified: modified, children)
        }
        return tree(build(root, at: home))
    }

    private static func inode(for url: URL) -> UInt64 {
        UInt64(truncatingIfNeeded: url.path.hashValue)
    }
}

/// A sizer that knows nothing, so only the tree counts.
struct EmptySizer: PathSizing {
    func item(at url: URL) async -> Item? { nil }
    func childNames(of directory: URL) async -> [String] { [] }
}
