import Foundation

@testable import FluffKit

/// The one fake command runner for every test.
///
/// Answers from a table keyed by the command line (executable path or tool name, then the
/// arguments). A command that is not in the table gets `otherwise`, or `toolNotFound` when that
/// is nil. Records every command it was asked to run.
final class FakeRunner: CommandRunning, @unchecked Sendable {
    enum Answer: Sendable {
        case output(CommandOutput)
        case error(CommandRunnerError)
    }

    let answers: [[String]: Answer]
    let otherwise: Answer?
    private let lock = NSLock()
    private var recorded: [Command] = []

    init(_ answers: [[String]: Answer], otherwise: Answer? = nil) {
        self.answers = answers
        self.otherwise = otherwise
    }

    /// Answers every command with the same output.
    convenience init(exitCode: Int32 = 0, stdout: String = "") {
        self.init([:], otherwise: .output(CommandOutput(exitCode: exitCode, stdout: stdout)))
    }

    /// Every command run so far, in order.
    var commands: [Command] { lock.withLock { recorded } }

    /// Command lines run so far, in order.
    var calls: [[String]] { commands.map(\.commandLine) }

    func run(_ command: Command) throws -> CommandOutput {
        lock.withLock { recorded.append(command) }
        switch answers[command.commandLine] ?? otherwise {
        case .output(let output): return output
        case .error(let error): throw error
        case nil: throw CommandRunnerError.toolNotFound(command.commandLine.first ?? "")
        }
    }
}
