import Foundation

/// Plain text output of the commands, one array element per line.
enum CLIText {
    // MARK: - status

    static func status(_ report: HealthReport) -> [String] {
        var lines = [
            "State:      \(report.state.rawValue)",
            "Free:       \(ByteFormat.string(report.free)) of \(ByteFormat.string(report.total))",
            "Purgeable:  \(ByteFormat.string(report.purgeable))",
        ]
        if let days = report.forecastDays {
            lines.append("Forecast:   full in about \(days) \(days == 1 ? "day" : "days")")
        } else {
            lines.append("Forecast:   none (flat trend or too little history)")
        }
        lines.append("SMART:      \(report.smart.rawValue)")
        lines.append("Snapshots:  \(report.localSnapshotCount) local")
        if report.smart == .failing {
            lines.append("")
            lines.append("The internal disk reports a failing SMART status. Back up now.")
        }
        if !report.topGrowers.isEmpty {
            lines.append("")
            lines.append("Grew most in 7 days:")
            lines += table(report.topGrowers.map { [ByteFormat.signedString($0.grownBytes), $0.name, $0.id] }, rightAligned: [0])
        }
        return lines
    }

    // MARK: - scan

    static func scan(_ result: CLIScanResult, full: Bool, home: URL) -> [String] {
        var lines: [String] = []
        let findings = sorted(result.findings)
        if findings.isEmpty {
            lines.append("No findings (\(full ? "full" : "quick") scan).")
        } else {
            lines.append("Findings (\(full ? "full" : "quick") scan):")
            lines.append("")
            var rows = [["TIER", "SIZE", "RULE", "NAME", ""]]
            rows += findings.map {
                [$0.rule.tier.rawValue, ByteFormat.string($0.bytes), $0.rule.id, $0.rule.name, $0.dataLoss == nil ? "" : "loses data"]
            }
            lines += table(rows, rightAligned: [1])
            lines.append("")
            for tier in [Tier.safe, .review] {
                let matching = findings.filter { $0.rule.tier == tier }
                let bytes = matching.reduce(Int64(0)) { $0 + $1.bytes }
                lines.append("\(tier == .safe ? "Safe:  " : "Review:") \(ByteFormat.string(bytes)) in \(count(matching.count, "finding"))")
            }
        }
        if !result.unavailable.isEmpty {
            lines.append("")
            lines.append("Not evaluated:")
            lines += table(result.unavailable.map { [$0.rule.id, reason($0.reason)] })
        }
        let denied = result.skipped.filter { $0.reason == .permissionDenied }.count
        if denied > 0 {
            lines.append("")
            lines.append("\(count(denied, "folder")) could not be read. Full Disk Access for your terminal lifts that.")
        }
        return lines
    }

    /// Safe first, then review, then manual. Largest first inside a tier.
    static func sorted(_ findings: [Finding]) -> [Finding] {
        let order: [Tier: Int] = [.safe: 0, .review: 1, .manual: 2]
        return findings.sorted {
            let left = order[$0.rule.tier] ?? 3
            let right = order[$1.rule.tier] ?? 3
            if left != right { return left < right }
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.rule.id < $1.rule.id
        }
    }

    static func reason(_ reason: UnavailableReason) -> String { reason.text }

    // MARK: - rules

    static func rules(_ catalog: RuleCatalog) -> [String] {
        var rows = [["ID", "TIER", "CATEGORY", "REMOVAL", "NAME", ""]]
        rows += catalog.rules.map {
            [$0.id, $0.tier.rawValue, $0.category.rawValue, $0.remove.kind.rawValue, $0.name, $0.dataLoss == nil ? "" : "loses data"]
        }
        return table(rows) + ["", count(catalog.rules.count, "rule")]
    }

    // MARK: - clean

    static func clean(_ summary: CLI.CleanSummary, home: URL) -> [String] {
        var lines: [String] = []
        let actions = summary.plan.actions
        if actions.isEmpty {
            lines.append("Nothing to clean.")
        } else {
            let total = actions.reduce(Int64(0)) { $0 + $1.estimatedBytes }
            lines.append("Plan: \(count(actions.count, "action")), about \(ByteFormat.string(total))")
            lines.append("")
            let rows = table(
                actions.map { [$0.method.rawValue, ByteFormat.string($0.estimatedBytes), $0.ruleID, target($0, home: home)] },
                rightAligned: [1])
            var printedLoss = Set<String>()
            for (action, row) in zip(actions, rows) {
                lines.append(row)
                if let text = summary.dataLoss[action.ruleID], printedLoss.insert(action.ruleID).inserted {
                    lines.append("    Loses data: \(text)")
                }
                if let note = summary.notes[action.id] {
                    lines.append("    Note: \(note)")
                }
            }
        }
        for id in summary.unavailableRuleIDs {
            lines.append("Left out: \(id) has nothing that can be removed here (its tool is missing or it lists no paths).")
        }
        for id in summary.notFoundRuleIDs {
            lines.append("Left out: \(id) found nothing on this machine.")
        }
        if !summary.notFoundRuleIDs.isEmpty, !summary.fullScan {
            lines.append("This was a quick scan. Rules that look through project folders need --full.")
        }
        guard !actions.isEmpty else { return lines }

        lines.append("")
        switch summary.mode {
        case .plan:
            lines.append("Nothing was changed. Run again with --yes to carry out this plan.")
            if !summary.dataLoss.isEmpty {
                lines.append("This plan loses data for good, so it also needs --accept-data-loss.")
            }
        case .refused:
            lines.append("Nothing was changed.")
        case .dryRun, .run:
            guard let report = summary.report else { break }
            lines.append(summary.mode == .dryRun ? "Dry run:" : "Results:")
            lines.append("")
            lines += table(report.results.map { [outcome($0.outcome, dryRun: report.dryRun), target($0.action, home: home)] })
            lines.append("")
            if report.dryRun {
                lines.append("Dry run. Nothing was changed.")
            } else {
                let freed = report.freedNow.map(ByteFormat.string) ?? "unknown"
                lines.append("Freed now: \(freed)")
                lines.append("In Trash, freed when you empty it: \(ByteFormat.string(report.movedToTrash))")
            }
        }
        return lines
    }

    static func target(_ action: CleanAction, home: URL) -> String {
        switch action.target {
        case .path(let url, _): return abbreviate(url, home: home)
        case .command(let arguments): return arguments.joined(separator: " ")
        }
    }

    static func outcome(_ outcome: ActionOutcome, dryRun: Bool) -> String {
        switch outcome {
        case .done: return dryRun ? "would run" : "done"
        case .refused(let reason): return "refused (\(reason.rawValue))"
        case .failed(let message): return "failed (\(message))"
        }
    }

    // MARK: - shared

    /// The path with the home directory written as `~`.
    static func abbreviate(_ url: URL, home: URL) -> String {
        let path = url.path(percentEncoded: false)
        var homePath = home.path(percentEncoded: false)
        while homePath.count > 1, homePath.hasSuffix("/") { homePath.removeLast() }
        if path == homePath { return "~" }
        if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
        return path
    }

    static func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }

    /// Rows as aligned columns with two leading spaces. The last column is never padded.
    static func table(_ rows: [[String]], rightAligned: Set<Int> = []) -> [String] {
        var widths: [Int] = []
        for row in rows {
            for (index, cell) in row.enumerated() {
                if index >= widths.count { widths.append(0) }
                widths[index] = max(widths[index], cell.count)
            }
        }
        return rows.map { row in
            var line = " "
            for (index, cell) in row.enumerated() {
                let padding = String(repeating: " ", count: max(0, widths[index] - cell.count))
                if rightAligned.contains(index) {
                    line += " " + padding + cell
                } else if index == row.count - 1 {
                    line += " " + cell
                } else {
                    line += " " + cell + padding
                }
                line += " "
            }
            while line.hasSuffix(" ") { line.removeLast() }
            return line
        }
    }
}
