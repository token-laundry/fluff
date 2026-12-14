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

/// What the command line asked for.
public enum CLICommand: Sendable, Equatable {
    case help
    case version
    case status(json: Bool)
    case scan(full: Bool, json: Bool)
    case rules(json: Bool)
    case clean(CLICleanOptions)
    /// A Model Context Protocol server on standard input and output, for AI assistants on this Mac.
    case mcp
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
    public static let usage = """
        Usage:
          fluff status [--json]
          fluff scan [--full] [--json]
          fluff rules [--json]
          fluff clean [--rule <id>...] [--full] [--dry-run] [--yes] [--accept-data-loss] [--json]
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

          mcp      Serves the read-only commands to an AI assistant on this Mac over standard
                   input and output (Model Context Protocol). It opens no network port and
                   cannot remove anything.

        Exit codes: 0 ok, 1 error, 2 refused by the guard.
        """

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
        case "status", "scan", "rules", "clean":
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
        default:
            return .clean(try cleanOptions(rest))
        }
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
