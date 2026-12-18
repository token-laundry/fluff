import Foundation

/// Options of `fluff clean`.
public struct CLICleanOptions: Sendable, Equatable {
    /// Rules named with `--rule`, in the order given, without repeats. Empty selects what the
    /// scan pre-selects.
    public var ruleIDs: [String]
    /// Carry the plan out. Without it the plan is printed and nothing else happens.
    public var yes: Bool
    /// Run every check of the delete engine without changing anything.
    public var dryRun: Bool
    /// Needed in addition to `yes` when the plan holds an action that loses data.
    public var acceptDataLoss: Bool
    public var json: Bool
    /// Scan the whole home folder first. Rules that look through project folders, such as
    /// stale `node_modules`, only match in a full scan.
    public var full: Bool

    public init(
        ruleIDs: [String] = [], yes: Bool = false, dryRun: Bool = false, acceptDataLoss: Bool = false, json: Bool = false,
        full: Bool = false
    ) {
        self.full = full
        self.ruleIDs = ruleIDs
        self.yes = yes
        self.dryRun = dryRun
        self.acceptDataLoss = acceptDataLoss
        self.json = json
    }
}

/// Options of `fluff large-files` and `fluff duplicates`.
public struct CLIFilesOptions: Sendable, Equatable {
    /// From `--min-size`. Nil takes the constant of the command.
    public var minimumBytes: Int64?
    /// From `--min-age`, in days. Only `large-files` takes it.
    public var minimumAgeDays: Int?
    public var json: Bool

    public init(minimumBytes: Int64? = nil, minimumAgeDays: Int? = nil, json: Bool = false) {
        self.minimumBytes = minimumBytes
        self.minimumAgeDays = minimumAgeDays
        self.json = json
    }
}

/// What the command line asked for.
public enum CLICommand: Sendable, Equatable {
    case help
    case version
    case status(json: Bool)
    case scan(full: Bool, json: Bool)
    case rules(json: Bool)
    case clean(CLICleanOptions)
    /// Large files outside the rules. Reads the scan only.
    case largeFiles(CLIFilesOptions)
    /// Files with identical content. Reads file contents, removes nothing.
    case duplicates(CLIFilesOptions)
    /// A Model Context Protocol server on standard input and output, for AI assistants on this Mac.
    case mcp
    /// Today's sample for the history: free space and a quick scan. Reads only.
    case record
}

/// The command line could not be understood.
public struct CLIUsageError: Error, Sendable, Equatable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

/// Hand written argument parsing. No dependency, no abbreviations, no combined short flags.
public enum CLIParser {
    public static var usage: String { usage(largeMinimum: LargeFiles.minimumBytes, duplicateMinimum: DuplicateFinder.minimumBytes) }

    /// The sizes in the text come from the constants, never from a number written here.
    static func usage(largeMinimum: Int64, duplicateMinimum: Int64) -> String {
        """
        Usage:
          fluff status [--json]
          fluff scan [--full] [--json]
          fluff rules [--json]
          fluff clean [--rule <id>...] [--full] [--dry-run] [--yes] [--accept-data-loss] [--json]
          fluff large-files [--min-size <size>] [--min-age <days>] [--json]
          fluff duplicates [--min-size <size>] [--json]
          fluff mcp
          fluff --version
          fluff --help

        Commands:
          status   Disk health: state, free space, forecast, SMART status.
          scan     What the rules found, with tier and size. --full reads the whole home folder.
          rules    The rule catalog.
          clean    Prints the plan and changes nothing. Without --rule the plan holds the
                   findings a scan pre-selects (safe tier). --rule names the rules instead.
                     --full               scan the whole home folder first, for rules that look
                                          through project folders (stale node_modules and the like)
                     --dry-run            run every safety check, change nothing
                     --yes                carry the plan out
                     --accept-data-loss   needed with --yes when an action loses data for good

          large-files
                   Your own large files that no rule covers, from a scan of the whole home
                   folder. Nothing in ~/Library, hidden folders, apps or other packages.
                   Lists only, removes nothing.
                     --min-size <size>    smallest file listed, such as 500MB or 2GB
                                          (default \(ByteFormat.string(largeMinimum)))
                     --min-age <days>     only files not modified for this many days

          duplicates
                   Files with identical content among the same files. Reads file contents,
                   which takes a while. Lists only, removes nothing.
                     --min-size <size>    smallest file compared
                                          (default \(ByteFormat.string(duplicateMinimum)))

          record   Notes today's free space and the bytes each rule finds in the history, as
                   the app does once a day. Does nothing when today is already recorded.
                   Reads only. The app can let macOS run it while the app is closed.

          mcp      Serves the read-only commands to an AI assistant on this Mac over standard
                   input and output (Model Context Protocol). It opens no network port and
                   cannot remove anything.

        Exit codes: 0 ok, 1 error, 2 refused by the guard.
        """
    }

    /// `arguments` without the program name.
    public static func parse(_ arguments: [String]) throws(CLIUsageError) -> CLICommand {
        guard let first = arguments.first else { return .help }
        let rest = Array(arguments.dropFirst())
        switch first {
        case "--help", "-h", "help":
            return .help
        case "--version", "-v":
            return .version
        case "mcp":
            if rest.contains("--help") || rest.contains("-h") { return .help }
            guard rest.isEmpty else { throw CLIUsageError("mcp takes no options") }
            return .mcp
        case "record":
            if rest.contains("--help") || rest.contains("-h") { return .help }
            guard rest.isEmpty else { throw CLIUsageError("record takes no options") }
            return .record
        case "status", "scan", "rules", "clean", "large-files", "duplicates":
            if rest.contains("--help") || rest.contains("-h") { return .help }
        default:
            throw CLIUsageError(first.hasPrefix("-") ? "unknown option '\(first)'" : "unknown command '\(first)'")
        }

        switch first {
        case "status":
            let flags = try self.flags(rest, command: first, allowed: ["--json"])
            return .status(json: flags.contains("--json"))
        case "scan":
            let flags = try self.flags(rest, command: first, allowed: ["--full", "--json"])
            return .scan(full: flags.contains("--full"), json: flags.contains("--json"))
        case "rules":
            let flags = try self.flags(rest, command: first, allowed: ["--json"])
            return .rules(json: flags.contains("--json"))
        case "large-files":
            return .largeFiles(try filesOptions(rest, command: first, takesAge: true))
        case "duplicates":
            return .duplicates(try filesOptions(rest, command: first, takesAge: false))
        default:
            return .clean(try cleanOptions(rest))
        }
    }

    private static func filesOptions(_ arguments: [String], command: String, takesAge: Bool) throws(CLIUsageError) -> CLIFilesOptions {
        var options = CLIFilesOptions()
        var index = 0
        /// The value of `name`, written as `name value` or `name=value`.
        func value(of name: String, in argument: String) throws(CLIUsageError) -> String? {
            if argument == name {
                guard index < arguments.count, !arguments[index].hasPrefix("-") else {
                    throw CLIUsageError("\(name) needs a value")
                }
                index += 1
                return arguments[index - 1]
            }
            guard argument.hasPrefix(name + "=") else { return nil }
            let text = String(argument.dropFirst(name.count + 1))
            guard !text.isEmpty else { throw CLIUsageError("\(name) needs a value") }
            return text
        }
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if argument == "--json" {
                options.json = true
            } else if let text = try value(of: "--min-size", in: argument) {
                guard let bytes = ByteSize.parse(text) else {
                    throw CLIUsageError("--min-size needs a size such as 500MB or 2GB, not '\(text)'")
                }
                guard bytes >= FileCandidates.scanFloorBytes else {
                    throw CLIUsageError(
                        "--min-size cannot be below \(ByteFormat.string(FileCandidates.scanFloorBytes)), the smallest file a scan lists")
                }
                options.minimumBytes = bytes
            } else if takesAge, let text = try value(of: "--min-age", in: argument) {
                guard let days = Int(text), days >= 0 else {
                    throw CLIUsageError("--min-age needs a whole number of days, not '\(text)'")
                }
                options.minimumAgeDays = days
            } else {
                throw CLIUsageError(unexpected(argument, command: command))
            }
        }
        return options
    }

    private static func flags(_ arguments: [String], command: String, allowed: Set<String>) throws(CLIUsageError) -> Set<String> {
        var seen = Set<String>()
        for argument in arguments {
            guard allowed.contains(argument) else {
                throw CLIUsageError(unexpected(argument, command: command))
            }
            seen.insert(argument)
        }
        return seen
    }

    private static func cleanOptions(_ arguments: [String]) throws(CLIUsageError) -> CLICleanOptions {
        var options = CLICleanOptions()
        var index = 0
        func addRule(_ id: String) {
            if !options.ruleIDs.contains(id) { options.ruleIDs.append(id) }
        }
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            switch argument {
            case "--yes": options.yes = true
            case "--dry-run": options.dryRun = true
            case "--accept-data-loss": options.acceptDataLoss = true
            case "--json": options.json = true
            case "--full": options.full = true
            case "--rule":
                // One or more ids follow, up to the next option.
                var taken = 0
                while index < arguments.count, !arguments[index].hasPrefix("-") {
                    addRule(arguments[index])
                    index += 1
                    taken += 1
                }
                guard taken > 0 else { throw CLIUsageError("--rule needs a rule id") }
            default:
                if argument.hasPrefix("--rule=") {
                    let id = String(argument.dropFirst("--rule=".count))
                    guard !id.isEmpty else { throw CLIUsageError("--rule needs a rule id") }
                    addRule(id)
                } else {
                    throw CLIUsageError(unexpected(argument, command: "clean"))
                }
            }
        }
        return options
    }

    private static func unexpected(_ argument: String, command: String) -> String {
        argument.hasPrefix("-")
            ? "unknown option '\(argument)' for \(command)"
            : "unexpected argument '\(argument)' for \(command)"
    }
}
