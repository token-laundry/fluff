import Foundation

/// Answers whether a repository tracks anything at or below a path.
public protocol GitTrackedChecking: Sendable {
    /// `repository` is the directory that holds the `.git` entry, `relativePath` is inside it.
    /// Throwing means the answer is unknown, and the guard then refuses the target.
    func containsTrackedFiles(repository: String, relativePath: String) throws -> Bool
}

public enum GitCheckError: Error, Equatable {
    case gitNotFound
    case gitFailed(Int32)
}

/// Asks `git ls-files` whether the repository tracks anything at or below the path.
public struct GitLsFilesCheck: GitTrackedChecking {
    /// Fixed lookup, in order. The `/usr/bin/git` shim is left out on purpose: without the
    /// developer tools it opens an install dialog instead of failing.
    public static let standardExecutables = [
        "/opt/homebrew/bin/git",
        "/usr/local/bin/git",
        "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
    ]

    /// Keeps the answer independent of user and system configuration, takes the path
    /// literally and does not write to the repository.
    static let environment = [
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_LITERAL_PATHSPECS": "1",
        "GIT_OPTIONAL_LOCKS": "0",
        "PATH": "/usr/bin:/bin",
    ]

    let runner: any CommandRunning
    let executables: [String]

    public init(runner: any CommandRunning = ProcessCommandRunner(), executables: [String] = GitLsFilesCheck.standardExecutables) {
        self.runner = runner
        self.executables = executables
    }

    public func containsTrackedFiles(repository: String, relativePath: String) throws -> Bool {
        guard let git = executables.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw GitCheckError.gitNotFound
        }
        // core.fsmonitor can name a program in the repository's own config. Never run it.
        let arguments = ["-c", "core.fsmonitor=false", "-C", repository, "ls-files", "-z", "--", relativePath]
        let output = try runner.run(Command(.path(git), arguments: arguments, environment: Self.environment))
        guard output.exitCode == 0 else { throw GitCheckError.gitFailed(output.exitCode) }
        return !output.stdoutBytes.isEmpty
    }
}
