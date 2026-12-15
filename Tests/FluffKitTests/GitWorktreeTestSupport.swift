import Foundation
import Testing

@testable import FluffKit

/// Answers the git worktree questions from tables, so most tests need no git.
final class FakeWorktrees: GitWorktreeInspecting, @unchecked Sendable {
    private let lock = NSLock()
    /// Worktree list by the real path of the main repository. A repository without an entry
    /// makes the question fail, as git does outside a repository.
    var lists: [String: [GitWorktreeEntry]] = [:]
    /// Real paths of worktrees that hold ignored files.
    var ignored: Set<String> = []
    /// Commits that no branch or tag holds.
    var unreachable: Set<String> = []
    /// Makes every question fail.
    var fails = false
    private var recorded: [String] = []

    /// The main repositories whose list was asked for, in order.
    var listCalls: [String] { lock.withLock { recorded } }

    func list(mainRepository: String) throws -> [GitWorktreeEntry] {
        lock.withLock { recorded.append(mainRepository) }
        guard !fails, let entries = lists[mainRepository] else { throw GitCheckError.gitFailed(128) }
        return entries
    }

    func hasIgnoredFiles(worktree: String) throws -> Bool {
        if fails { throw GitCheckError.gitNotFound }
        return ignored.contains(worktree)
    }

    func isReachable(commit: String, mainRepository: String) throws -> Bool {
        if fails { throw GitCheckError.gitNotFound }
        return !unreachable.contains(commit)
    }
}

/// Repositories and linked worktrees built by hand below a fake home: the `.git` directory,
/// the `.git` file and the record under `.git/worktrees`, as git lays them out. The fake git
/// lists what was built, unless a test says otherwise.
final class WorktreeFixture {
    let f: FakeHome
    let git = FakeWorktrees()

    static let rule = Rule(
        id: "test.worktrees", name: "Test worktrees", category: .languages, tier: .review,
        detect: Detect(kind: .gitWorktree, staleDays: 30), remove: Removal(kind: .gitWorktree),
        why: "Test.", restore: "Test.", dataLoss: "Ignored files are deleted for good.")

    init() throws {
        f = try FakeHome()
    }

    var home: URL { URL(fileURLWithPath: f.home) }

    /// The real path of something below home, as git and the guard report it.
    func real(_ relative: String) -> String { f.realHome + "/" + relative }

    /// A main repository at `path`, listed by git as its own main worktree.
    @discardableResult func repo(at path: String, listed: Bool = true) throws -> String {
        try f.dir(path + "/.git/worktrees")
        try f.file(path + "/.git/HEAD")
        try f.file(path + "/README.txt")
        let real = try #require(GitWorktreeMatcher.realPath(path))
        if listed { git.lists[real] = [GitWorktreeEntry(path: real, head: "a1", branch: "refs/heads/main")] }
        return real
    }

    /// A linked worktree at `path` of the repository at the real path `main`.
    @discardableResult func worktree(
        at path: String, of main: String, name: String = "wt", listed: Bool = true, locked: Bool = false, detachedAt head: String? = nil
    ) throws -> String {
        try f.file(path + "/src/file.txt")
        try f.dir(main + "/.git/worktrees/" + name)
        try Data("gitdir: \(main)/.git/worktrees/\(name)\n".utf8).write(to: URL(fileURLWithPath: path + "/.git"))
        let real = try #require(GitWorktreeMatcher.realPath(path))
        if listed {
            git.lists[main, default: []].append(
                GitWorktreeEntry(
                    path: real, head: head ?? "b2", branch: head == nil ? "refs/heads/\(name)" : nil,
                    isDetached: head != nil, isLocked: locked))
        }
        return path
    }

    /// A main repository at `~/work/app` and one worktree of it at `~/work/app-feature`.
    func standard() throws -> (main: String, worktree: String) {
        let main = try repo(at: f.h("work/app"))
        return (main, try worktree(at: f.h("work/app-feature"), of: main))
    }

    /// Sets the modification time of every file the fixture wrote into the worktree.
    func age(_ worktree: String, days: Double, now: Date) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: worktree + "/src/file.txt")
    }

    func makeGuard(tracked: Bool = false) -> FluffKit.Guard {
        f.makeGuard(git: FakeGit(.success(tracked)), worktrees: git)
    }

    func action(_ path: String, rule: Rule = WorktreeFixture.rule, method: RemovalMethod = .gitWorktree, inode: UInt64?? = nil) -> CleanAction {
        CleanAction(
            ruleID: rule.id, method: method, target: .path(URL(fileURLWithPath: path), inode: inode ?? f.inode(path)), estimatedBytes: 10)
    }

    func decide(
        _ path: String, rule: Rule = WorktreeFixture.rule, method: RemovalMethod = .gitWorktree, inode: UInt64?? = nil, tracked: Bool = false
    ) -> GuardWorktreeDecision {
        makeGuard(tracked: tracked).checkWorktree(action(path, rule: rule, method: method, inode: inode), catalog: [rule])
    }

    func matcher(ignore: IgnoreList = .empty, tracked: Bool = false) -> GitWorktreeMatcher {
        GitWorktreeMatcher(home: home, ignore: ignore, gitCheck: FakeGit(.success(tracked)), inspector: git)
    }

    /// A scan tree over the fake home with one directory per path, relative to home.
    func tree(_ sizes: [String: Int64]) -> SizeTree {
        TreeBuilder.tree(home: home, sizes: sizes)
    }
}

extension GuardWorktreeDecision {
    var reason: RefusalReason? {
        if case .refused(let reason, _) = self { return reason }
        return nil
    }

    var detail: String {
        if case .refused(_, let detail) = self { return detail }
        return ""
    }

    var verified: VerifiedWorktree? {
        if case .allowed(let worktree) = self { return worktree }
        return nil
    }
}

/// Real git for the few end to end tests, with the environment the app uses. Every
/// repository it touches lies below a fake home in a temporary directory.
struct RealGit {
    let executable: String

    /// Nil when git is not installed, and the test then has nothing to check.
    init?() {
        guard let found = GitWorktreeCommands.executable(among: GitLsFilesCheck.standardExecutables) else { return nil }
        executable = found
    }

    @discardableResult func callAsFunction(_ arguments: String..., in directory: String) throws -> String {
        let identity = ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"]
        let output = try ProcessCommandRunner().run(
            Command(.path(executable), arguments: identity + ["-C", directory] + arguments, environment: GitLsFilesCheck.environment))
        try #require(output.exitCode == 0, "git \(arguments.joined(separator: " "))")
        return output.stdout
    }
}
