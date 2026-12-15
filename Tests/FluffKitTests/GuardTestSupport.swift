import Foundation

@testable import FluffKit

struct TestFailure: Error {}

/// Records what the guard asked and answers with a fixed result.
final class FakeGit: GitTrackedChecking, @unchecked Sendable {
    private let lock = NSLock()
    private let answer: Result<Bool, TestFailure>
    private var recorded: [[String]] = []

    init(_ answer: Result<Bool, TestFailure> = .success(false)) {
        self.answer = answer
    }

    var calls: [[String]] {
        lock.withLock { recorded }
    }

    func containsTrackedFiles(repository: String, relativePath: String) throws -> Bool {
        lock.withLock { recorded.append([repository, relativePath]) }
        return try answer.get()
    }
}

/// A fake home directory inside a temporary directory, removed again when the fixture goes away.
/// Everything the guard tests create lives below `base`.
final class FakeHome {
    let base: String
    private var locked: [String] = []

    init() throws {
        base = FileManager.default.temporaryDirectory.path(percentEncoded: false)
            + "fluff-guard-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: base + "/home", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: base + "/outside", withIntermediateDirectories: true)
    }

    deinit {
        for path in locked {
            chmod(path, 0o700)
        }
        try? FileManager.default.removeItem(atPath: base)
    }

    var home: String { base + "/home" }

    /// Home with every symlink above it resolved, as the guard reports it.
    var realHome: String {
        let resolved = realpath(home, nil)!
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func h(_ relative: String) -> String { home + "/" + relative }
    func o(_ relative: String) -> String { base + "/outside/" + relative }

    @discardableResult func dir(_ path: String) throws -> String {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    @discardableResult func file(_ path: String) throws -> String {
        try dir((path as NSString).deletingLastPathComponent)
        try Data("x".utf8).write(to: URL(fileURLWithPath: path))
        return path
    }

    @discardableResult func link(_ path: String, to destination: String) throws -> String {
        try dir((path as NSString).deletingLastPathComponent)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: destination)
        return path
    }

    /// Makes a directory unreadable until the fixture is torn down.
    func lock(_ path: String) {
        chmod(path, 0)
        locked.append(path)
    }

    func inode(_ path: String) -> UInt64? {
        var info = stat()
        return lstat(path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    func makeGuard(
        home: String? = nil,
        denylist: GuardDenylist = .standard,
        apps: Result<[RunningApp], TestFailure> = .success([]),
        git: any GitTrackedChecking = FakeGit(),
        worktrees: any GitWorktreeInspecting = GitWorktreeCommands(),
        safe: Set<String> = [],
        caseSensitive: Bool? = nil
    ) -> FluffKit.Guard {
        Guard(
            home: URL(fileURLWithPath: home ?? self.home),
            denylist: denylist,
            runningApps: { try apps.get() },
            gitCheck: git,
            worktrees: worktrees,
            rulesSafeWhileRunning: safe,
            caseSensitive: caseSensitive
        )
    }

    /// Checks `path` with the inode it has right now, unless told otherwise.
    func decide(
        _ path: String,
        _ rule: Rule,
        inode: UInt64?? = nil,
        kind: FileKind? = nil,
        with guardUnderTest: FluffKit.Guard? = nil
    ) -> GuardDecision {
        let recorded = inode ?? self.inode(path)
        return (guardUnderTest ?? makeGuard()).check(GuardTarget(path: path, inode: recorded, kind: kind), rule: rule)
    }
}

enum Rules {
    static func make(_ id: String, _ detect: Detect, remove: Removal = Removal(kind: .delete)) -> Rule {
        Rule(id: id, name: id, category: .system, tier: .safe, detect: detect, remove: remove, why: "test", restore: "test")
    }

    static func paths(_ patterns: String...) -> Rule {
        make("test.paths", Detect(kind: .paths, paths: patterns))
    }

    static let caches = paths("~/Library/Caches/go-build", "~/Library/Caches/*.ShipIt", "~/.npm/_cacache")
    static let downloads = make("test.downloads", Detect(kind: .downloads, extensions: [".dmg", "zip"]))
    static let artifact = make("test.artifact", Detect(kind: .artifact, names: ["node_modules"], markers: ["package.json", "", "a/b"]))
    static let orphan = make("test.orphan", Detect(kind: .orphan), remove: Removal(kind: .trash))
    static let command = make(
        "test.command",
        Detect(kind: .command, command: ["tool", "df"]),
        remove: Removal(kind: .command, command: ["tool", "prune"], fallback: .delete)
    )
}

extension GuardDecision {
    var reason: RefusalReason? {
        if case .refused(let reason, _) = self { return reason }
        return nil
    }

    var resolvedPath: String? {
        if case .allowed(let path) = self { return path }
        return nil
    }

    var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}
