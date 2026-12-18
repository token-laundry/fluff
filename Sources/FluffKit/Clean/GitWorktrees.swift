import Foundation

/// What the `.git` file of a linked worktree says: which repository the worktree belongs to.
///
/// A linked worktree holds a `.git` FILE with one line, `gitdir: <main>/.git/worktrees/<name>`.
/// A submodule holds a `.git` file too, but it points into `.git/modules`, and a main worktree
/// holds a `.git` directory. Only the first shape is accepted here.
struct GitWorktreeLink: Equatable, Sendable {
    /// The real path of the main repository: the directory that holds the `.git` directory.
    let mainRepository: String
    /// The path entries of `mainRepository`, from the filesystem root down.
    let mainEntries: [PathEntry]

    /// The longest `.git` file that is read. A real one is a single short line.
    static let maxFileBytes = 4096

    /// Reads `<worktree>/.git` and follows it. Nil when the entry is not a regular file, does
    /// not hold exactly one `gitdir:` line, or the line does not lead to an existing
    /// `<main>/.git/worktrees/<name>` directory with a real `.git` directory in it.
    /// Reads only. `worktree` must be a real path, as the guard's resolver returns it.
    static func read(worktree: String) -> GitWorktreeLink? {
        let gitFile = worktree + "/.git"
        guard (try? PathResolver.probe(gitFile, name: ".git"))?.kind == .file,
            let target = gitdir(in: gitFile)
        else { return nil }
        // Git writes an absolute path. With `worktree.useRelativePaths` it is relative to the worktree.
        let full = target.hasPrefix("/") ? target : worktree + "/" + target
        guard let resolved = try? PathResolver.resolve(full, followFinal: true, marker: nil) else { return nil }
        let entries = resolved.entries
        guard entries.count >= 4 else { return nil }
        let admin = entries[entries.count - 1]
        let worktrees = entries[entries.count - 2]
        let gitDirectory = entries[entries.count - 3]
        guard admin.kind == .directory,
            worktrees.name == "worktrees", worktrees.kind == .directory,
            gitDirectory.name == ".git", gitDirectory.kind == .directory
        else { return nil }
        let main = Array(entries.dropLast(3))
        return GitWorktreeLink(mainRepository: PathResolver.path(of: main), mainEntries: main)
    }

    /// The path after `gitdir: ` when the file holds that one line and nothing else.
    static func gitdir(in file: String) -> String? {
        let descriptor = open(file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var buffer = [UInt8](repeating: 0, count: maxFileBytes + 1)
        let count = Darwin.read(descriptor, &buffer, buffer.count)
        guard count > 0, count <= maxFileBytes, !buffer[..<count].contains(0) else { return nil }
        return gitdir(inText: String(decoding: buffer[..<count], as: UTF8.self))
    }

    static func gitdir(inText text: String) -> String? {
        let prefix = "gitdir: "
        // Git writes one line that ends with a line feed. A carriage return is not part of it.
        guard !text.unicodeScalars.contains("\r") else { return nil }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while lines.last == "" { lines.removeLast() }
        guard lines.count == 1, let line = lines.first, line.hasPrefix(prefix) else { return nil }
        let path = String(line.dropFirst(prefix.count))
        return path.isEmpty ? nil : path
    }
}

/// One entry of `git worktree list --porcelain`.
public struct GitWorktreeEntry: Sendable, Equatable {
    /// The worktree's path as git prints it.
    public let path: String
    /// The commit `HEAD` names. Nil for a bare entry.
    public let head: String?
    /// The branch checked out, such as `refs/heads/main`. Nil when `HEAD` is detached.
    public let branch: String?
    public let isDetached: Bool
    public let isLocked: Bool
    public let isBare: Bool

    public init(path: String, head: String? = nil, branch: String? = nil, isDetached: Bool = false, isLocked: Bool = false, isBare: Bool = false) {
        self.path = path
        self.head = head
        self.branch = branch
        self.isDetached = isDetached
        self.isLocked = isLocked
        self.isBare = isBare
    }

    /// Parses the output of `git worktree list --porcelain -z`: one attribute per NUL, an
    /// empty attribute between worktrees. The first entry is the main worktree.
    static func parse(_ output: Data) -> [GitWorktreeEntry] {
        var entries: [GitWorktreeEntry] = []
        var path: String?
        var head: String?
        var branch: String?
        var detached = false
        var locked = false
        var bare = false
        func flush() {
            if let path {
                entries.append(
                    GitWorktreeEntry(path: path, head: head, branch: branch, isDetached: detached, isLocked: locked, isBare: bare))
            }
            path = nil
            head = nil
            branch = nil
            detached = false
            locked = false
            bare = false
        }
        for field in output.split(separator: 0, omittingEmptySubsequences: false) {
            let text = String(decoding: field, as: UTF8.self)
            if text.isEmpty {
                flush()
            } else if text.hasPrefix("worktree ") {
                flush()
                path = String(text.dropFirst("worktree ".count))
            } else if text.hasPrefix("HEAD ") {
                head = String(text.dropFirst("HEAD ".count))
            } else if text.hasPrefix("branch ") {
                branch = String(text.dropFirst("branch ".count))
            } else if text == "detached" {
                detached = true
            } else if text == "bare" {
                bare = true
            } else if text == "locked" || text.hasPrefix("locked ") {
                locked = true
            }
        }
        flush()
        return entries
    }
}

/// Read-only questions to git about worktrees. Nothing here changes a repository.
/// Throwing means the answer is unknown: the matcher then leaves the worktree out and the
/// guard refuses it.
public protocol GitWorktreeInspecting: Sendable {
    /// The worktrees of the repository at `mainRepository`, the main one first.
    func list(mainRepository: String) throws -> [GitWorktreeEntry]
    /// Whether the worktree holds files git ignores. `git worktree remove` deletes those.
    func hasIgnoredFiles(worktree: String) throws -> Bool
    /// Whether a branch or a tag of the repository contains `commit`.
    func isReachable(commit: String, mainRepository: String) throws -> Bool
}

/// Asks git through the command runner, with the fixed executable lookup and the fixed
/// environment of `GitLsFilesCheck`. Also the one place that knows the argument list of the
/// removal, which the executor runs.
public struct GitWorktreeCommands: GitWorktreeInspecting {
    /// In front of every git call. `core.fsmonitor` can name a program in the repository's
    /// own config. Never run it.
    static let prefix = ["-c", "core.fsmonitor=false"]

    /// Seconds a read-only question may take.
    static let timeout: TimeInterval = 60

    let runner: any CommandRunning
    let executables: [String]
    /// Where the user's git ignore file is looked up, see `GitUserExcludes`.
    let home: String

    public init(
        runner: any CommandRunning = ProcessCommandRunner(),
        executables: [String] = GitLsFilesCheck.standardExecutables,
        home: String = NSHomeDirectory()
    ) {
        self.runner = runner
        self.executables = executables
        self.home = home
    }

    /// The first installed git of the fixed lookup.
    static func executable(among executables: [String]) -> String? {
        executables.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The arguments that remove one linked worktree. Built from two verified paths and
    /// nothing else, so no part of it comes from a rule file. There is no `--force`: git
    /// itself refuses a worktree with modified or untracked files, and a locked one.
    /// `excludes` is `GitUserExcludes.arguments`: with the user's ignore file git judges
    /// "untracked" the way it does in the user's terminal.
    static func removeArguments(mainRepository: String, worktree: String, excludes: [String] = []) -> [String] {
        prefix + excludes + ["-C", mainRepository, "worktree", "remove", "--", worktree]
    }

    public func list(mainRepository: String) throws -> [GitWorktreeEntry] {
        GitWorktreeEntry.parse(try run(["-C", mainRepository, "worktree", "list", "--porcelain", "-z"]))
    }

    public func hasIgnoredFiles(worktree: String) throws -> Bool {
        let arguments = ["-C", worktree, "ls-files", "--others", "--ignored", "--exclude-standard", "--directory", "-z"]
        return try !run(GitUserExcludes.arguments(home: home) + arguments).isEmpty
    }

    public func isReachable(commit: String, mainRepository: String) throws -> Bool {
        guard !commit.isEmpty, commit.allSatisfy(\.isHexDigit) else { throw GitCheckError.gitFailed(-1) }
        let arguments = ["-C", mainRepository, "for-each-ref", "--count=1", "--contains", commit, "refs/heads", "refs/tags", "refs/remotes"]
        return try !run(arguments).isEmpty
    }

    private func run(_ arguments: [String]) throws -> Data {
        guard let git = Self.executable(among: executables) else { throw GitCheckError.gitNotFound }
        let output = try runner.run(
            Command(.path(git), arguments: Self.prefix + arguments, environment: GitLsFilesCheck.environment, timeout: Self.timeout))
        guard output.exitCode == 0 else { throw GitCheckError.gitFailed(output.exitCode) }
        return output.stdoutBytes
    }
}
