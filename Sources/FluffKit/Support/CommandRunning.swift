import Foundation

/// An external tool to run: an executable, an argument array, and optionally an explicit
/// environment and a time limit. There is no shell anywhere, so arguments reach the tool literally.
public struct Command: Sendable, Equatable {
    public enum Executable: Sendable, Equatable {
        /// An absolute path to the executable.
        case path(String)
        /// A bare tool name, looked up by the runner in its fixed search directories. Never `PATH`.
        case tool(String)
    }

    public var executable: Executable
    public var arguments: [String]
    /// The complete environment of the child process. Nil inherits the environment of this process.
    public var environment: [String: String]?
    /// Seconds before the command is stopped and `CommandRunnerError.timedOut` is thrown. Nil waits.
    public var timeout: TimeInterval?

    public init(
        _ executable: Executable,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        timeout: TimeInterval? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.timeout = timeout
    }

    /// The executable path or tool name followed by the arguments.
    public var commandLine: [String] {
        switch executable {
        case .path(let path): [path] + arguments
        case .tool(let name): [name] + arguments
        }
    }
}

/// What a finished command printed to standard output, and how it exited.
public struct CommandOutput: Sendable, Equatable {
    public let exitCode: Int32
    public let stdoutBytes: Data

    public init(exitCode: Int32, stdoutBytes: Data) {
        self.exitCode = exitCode
        self.stdoutBytes = stdoutBytes
    }

    public init(exitCode: Int32, stdout: String) {
        self.init(exitCode: exitCode, stdoutBytes: Data(stdout.utf8))
    }

    /// Standard output decoded as UTF-8.
    public var stdout: String { String(decoding: stdoutBytes, as: UTF8.self) }
}

public enum CommandRunnerError: Error, Sendable, Equatable {
    /// The executable is not in any of the fixed search directories.
    case toolNotFound(String)
    /// The process could not be started.
    case launchFailed(String)
    /// The command ran longer than allowed and was stopped.
    case timedOut
}

/// Runs an external tool. Injected so tests can answer with recorded output.
public protocol CommandRunning: Sendable {
    /// Runs `command` and blocks until it ends. Throws when it cannot be started or times out.
    /// A non zero exit code is not an error, it is in the output.
    func run(_ command: Command) throws -> CommandOutput
}

extension CommandRunning {
    /// Runs `command` on a detached task, so a slow tool does not hold a thread of the caller's executor.
    public func runInBackground(_ command: Command) async throws -> CommandOutput {
        try await Task.detached(priority: .utility) {
            try self.run(command)
        }.value
    }
}

/// Runs tools with `Process` and an argument array. Bare tool names are looked up in a fixed list
/// of directories instead of `PATH`. Standard input and standard error are the null device.
public struct ProcessCommandRunner: CommandRunning {
    /// Where tools are looked up, in order.
    public static let defaultSearchDirectories: [URL] = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/local/go/bin",
        "/Applications/Docker.app/Contents/Resources/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ].map { URL(fileURLWithPath: $0, isDirectory: true) }
        // Where per-user installers put tools: uv and pipx, rustup, Go.
        + [".local/bin", ".cargo/bin", "go/bin"].map {
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0, isDirectory: true)
        }

    public let searchDirectories: [URL]

    public init(searchDirectories: [URL] = Self.defaultSearchDirectories) {
        self.searchDirectories = searchDirectories
    }

    /// The executable for `tool`, or nil when it is not installed in a search directory.
    public func executable(for tool: String) -> URL? {
        guard !tool.isEmpty, !tool.contains("/") else { return nil }
        return searchDirectories
            .map { $0.appendingPathComponent(tool) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public func run(_ command: Command) throws -> CommandOutput {
        let executable: URL
        switch command.executable {
        case .path(let path):
            guard path.hasPrefix("/") else { throw CommandRunnerError.launchFailed("not an absolute path: \(path)") }
            executable = URL(fileURLWithPath: path)
        case .tool(let name):
            guard let found = self.executable(for: name) else { throw CommandRunnerError.toolNotFound(name) }
            executable = found
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = command.arguments
        if let environment = command.environment {
            process.environment = environment
        }
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw CommandRunnerError.launchFailed(error.localizedDescription)
        }

        var deadline: DispatchWorkItem?
        if let timeout = command.timeout {
            let item = DispatchWorkItem { [process] in
                if process.isRunning { process.terminate() }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: item)
            deadline = item
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline?.cancel()
        if command.timeout != nil, process.terminationReason == .uncaughtSignal, process.terminationStatus == SIGTERM {
            throw CommandRunnerError.timedOut
        }
        return CommandOutput(exitCode: process.terminationStatus, stdoutBytes: data)
    }
}
