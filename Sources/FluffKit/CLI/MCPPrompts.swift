import Foundation

/// A ready-made request the MCP server offers. An assistant lists them, and some show them as
/// commands: Claude Code as `/mcp__fluff__why_full`. A prompt is only text that tells the
/// assistant which tools to call, so it can do nothing the tools cannot.
public struct MCPPrompt: Sendable, Equatable {
    /// One value the person fills in when they pick the prompt.
    public struct Argument: Sendable, Equatable {
        public let name: String
        public let description: String
    }

    public let name: String
    /// The request as a person would ask it. Shown in lists and in Settings.
    public let title: String
    public let description: String
    public let argument: Argument?
    /// The message the assistant gets. `{value}` stands for the argument.
    let template: String

    /// The message for the assistant, with the argument filled in.
    public func text(argument value: String? = nil) -> String {
        template.replacingOccurrences(of: "{value}", with: value ?? "")
    }

    public static let all: [MCPPrompt] = [
        MCPPrompt(
            name: "why_full",
            title: "Why is my disk full?",
            description: "What fills the disk, what has been growing, and how much could come back.",
            argument: nil,
            template: """
                Use the Fluff tools to explain what fills the disk of this Mac. Call disk_status, then scan. \
                Say how much is free and whether that is tight, name the largest findings with their sizes and \
                tiers, and say what has been growing. Give sizes in GB or MB, not bytes. End with how much the \
                safe tier would give back. Do not remove anything.
                """),
        MCPPrompt(
            name: "what_grew",
            title: "What grew this month?",
            description: "What has taken more space lately, and at what pace.",
            argument: nil,
            template: """
                Use the Fluff tool disk_status and report what has grown on this Mac. List topGrowers and \
                trends with how much each grew, over how many days and at what pace per week, and point out \
                the ones marked steady. Give sizes in GB or MB, not bytes. If there is no history yet, say \
                that Fluff needs a few days of scans before it can tell. Do not remove anything.
                """),
        MCPPrompt(
            name: "safe_cleanup",
            title: "What can I safely clean up?",
            description: "A cleanup plan for the safe tier: every path and command, and how to carry it out.",
            argument: nil,
            template: """
                Use the Fluff tool plan_cleanup without rules to plan a cleanup of the safe tier. List what the \
                plan would remove, grouped by rule, with sizes in GB or MB and the total. For each rule say in \
                a few words why it is safe and how the data comes back. Nothing is changed by the plan and \
                you cannot carry it out: tell me to open Clean Up in the Fluff app, or to run the command in \
                carryOutWith myself.
                """),
        MCPPrompt(
            name: "explain_rule",
            title: "Explain a cleanup rule",
            description: "What one rule covers, why it can go, how it comes back and whether data is lost.",
            argument: Argument(name: "rule", description: "Rule id, such as npm.cache, or a few words about it."),
            template: """
                Use the Fluff tool explain_rule for "{value}". If that is not a rule id, call list_rules and \
                pick the rule that fits best, saying which one you picked. Explain what the rule covers, why \
                it can be removed, how the data comes back and whether anything is lost for good. Do not \
                remove anything.
                """),
    ]

    public static func named(_ name: String) -> MCPPrompt? {
        all.first { $0.name == name }
    }

    /// The entry in a `prompts/list` reply.
    var listing: [String: Any] {
        var entry: [String: Any] = ["name": name, "title": title, "description": description]
        if let argument {
            entry["arguments"] = [["name": argument.name, "description": argument.description, "required": true]]
        }
        return entry
    }
}
