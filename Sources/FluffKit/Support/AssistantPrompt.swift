import Foundation

/// A prompt about one finding, for an AI assistant the person uses on this Mac.
///
/// Some findings cannot be judged from a rule alone. An assistant's own data is the
/// example: the assistant that wrote it can tell which sessions still need it. Fluff sends
/// nothing anywhere. It only writes the text, which the person reads and copies. The prompt
/// asks for advice and forbids removal, so removing stays with the person.
public enum AssistantPrompt {
    /// Paths listed in the prompt. The rest is summed up in one line.
    public static let pathLimit = 30

    /// - Parameters:
    ///   - grownBytes: How much the rule's finding grew in the last week, when the history knows.
    public static func text(for finding: Finding, home: URL, grownBytes: Int64? = nil) -> String {
        let rule = finding.rule
        var lines: [String] = []
        lines.append("I am freeing disk space on my Mac. The disk tool Fluff found the data below and I am not sure what is safe to remove. Help me decide. Do not delete, move or change anything. Only look and advise.")
        lines.append("")
        lines.append("What Fluff found")
        lines.append("- Finding: \(rule.name) (rule \(rule.id), tier \(rule.tier.rawValue))")
        lines.append("- Size at the last scan: \(ByteFormat.string(finding.bytes))")
        if let grownBytes, grownBytes > 0 {
            lines.append("- Growth over the last week: \(ByteFormat.string(grownBytes))")
        }
        lines.append("- Why Fluff lists it: \(rule.why)")
        lines.append("- How it comes back, per Fluff: \(rule.restore)")
        if let dataLoss = rule.dataLoss {
            lines.append("- What is lost for good, per Fluff: \(dataLoss)")
        }

        let items = finding.items.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.url.path < $1.url.path }
        if items.isEmpty {
            if let command = rule.remove.command, !command.isEmpty {
                lines.append("- Fluff would remove it by running: \(command.joined(separator: " "))")
            }
        } else {
            lines.append("")
            lines.append(items.count == 1 ? "Path" : "Paths, largest first")
            for item in items.prefix(pathLimit) {
                lines.append("- \(CleanUpText.displayPath(item.url, home: home)) (\(ByteFormat.string(item.bytes)))")
            }
            if items.count > pathLimit {
                let rest = items.dropFirst(pathLimit)
                lines.append("- and \(rest.count) more, \(ByteFormat.string(rest.reduce(0) { $0 + $1.bytes })) together")
            }
        }

        lines.append("")
        lines.append("What I need from you")
        lines.append("1. Look at what is inside these paths and say what each part is for.")
        lines.append("2. Say what is still in use: by a running app, by your own sessions and projects, or by other sessions of the same assistant. If you cannot tell, say so.")
        lines.append("3. Sort it into: safe to remove, removable at a cost (name the cost), and do not remove.")
        lines.append("4. For what is safe, give the safest way to remove it. Prefer the tool's own cleanup command or setting over deleting files by hand.")
        lines.append("5. Ask me before you assume anything about what I still need.")
        lines.append("")
        lines.append("If the Fluff MCP server is connected, you can read the scan results and the rule yourself (scan, explain_rule, plan_cleanup). It only reads.")
        return lines.joined(separator: "\n")
    }
}
