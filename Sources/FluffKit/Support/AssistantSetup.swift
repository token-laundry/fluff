import Foundation

/// How an AI assistant on this Mac reaches Fluff: the `fluff` binary inside the app
/// bundle, started by the assistant as `fluff mcp`. Nothing here writes any file. The app
/// shows the command and the user runs it, so no other program's settings change unasked.
public struct AssistantSetup: Sendable, Equatable {
    /// Where the binary sits inside the app bundle. Not `Contents/MacOS`: on a file system that
    /// ignores case, `fluff` there would be the app's own executable `Fluff`.
    public static let helperPath = "Contents/Helpers/fluff"
    /// The name the server is registered under.
    public static let serverName = "fluff"

    /// The binary an assistant starts.
    public let executable: URL

    public init(executable: URL) {
        self.executable = executable
    }

    /// The setup for the app at `appBundle`, or nil when that build carries no binary.
    public static func bundled(in appBundle: URL, fileManager: FileManager = .default) -> AssistantSetup? {
        let url = appBundle.appendingPathComponent(helperPath)
        return fileManager.isExecutableFile(atPath: url.path) ? AssistantSetup(executable: url) : nil
    }

    /// The command that registers the server with Claude Code. User scope, because the disk
    /// belongs to the whole Mac: without it the server exists only in the folder the command
    /// was run in.
    public var claudeCodeCommand: String {
        "claude mcp add --scope user \(Self.serverName) -- \(Self.shellQuoted(executable.path)) mcp"
    }

    /// What to ask once the assistant is connected, as a person would say it.
    public static var exampleQuestions: [String] {
        MCPPrompt.all.filter { $0.argument == nil }.map(\.title)
    }

    /// What to type in Claude Code to see the ready-made requests as commands.
    public static var claudeCodeCommandPrefix: String {
        "/mcp__\(serverName)__"
    }

    /// The Claude Code command for one ready-made request.
    public static func claudeCodeCommand(for prompt: MCPPrompt) -> String {
        claudeCodeCommandPrefix + prompt.name
    }

    /// The entry for assistants that are set up with an `mcpServers` object in a JSON file.
    public var jsonEntry: String {
        let entry: [String: Any] = [Self.serverName: ["command": executable.path, "args": ["mcp"]]]
        let data = (try? JSONSerialization.data(
            withJSONObject: entry, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// `text` as one shell word. Left as it is when it holds nothing a shell reads specially.
    static func shellQuoted(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+")
        if !text.isEmpty, text.unicodeScalars.allSatisfy(plain.contains) { return text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
