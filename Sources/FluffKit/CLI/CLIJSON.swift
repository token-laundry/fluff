import Foundation

/// JSON output of the commands. Every document is one object with a `schemaVersion`.
///
/// Fields are always present. A value that does not apply is `null`, never left out, so
/// scripts can rely on the shape. Sizes are bytes, dates are ISO 8601 in UTC, paths are absolute.
enum CLIJSON {
    /// Pretty printed with sorted keys, so the output is stable from run to run.
    static func string(_ object: [String: Any]) -> String {
        var document = object
        document["schemaVersion"] = CLI.schemaVersion
        let data = try? JSONSerialization.data(
            withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func status(_ report: HealthReport) -> [String: Any] {
        [
            "state": report.state.rawValue,
            "totalBytes": report.total,
            "freeBytes": report.free,
            "purgeableBytes": report.purgeable,
            "forecastDays": orNull(report.forecastDays),
            "smart": report.smart.rawValue,
            "localSnapshotCount": report.localSnapshotCount,
            "topGrowers": report.topGrowers.map { ["id": $0.id, "name": $0.name, "grownBytes": $0.grownBytes] as [String: Any] },
            "trends": report.trends.map {
                [
                    "id": $0.id, "name": $0.name, "bytes": $0.bytes, "grownBytes": $0.grownBytes, "days": $0.days,
                    "bytesPerWeek": $0.bytesPerWeek, "steady": $0.isSteady,
                ] as [String: Any]
            },
        ]
    }

    static func scan(_ result: CLIScanResult, full: Bool) -> [String: Any] {
        let findings = CLIText.sorted(result.findings)
        func total(_ tier: Tier) -> Int64 {
            findings.filter { $0.rule.tier == tier }.reduce(0) { $0 + $1.bytes }
        }
        return [
            "mode": full ? "full" : "quick",
            "findings": findings.map(finding),
            "safeBytes": total(.safe),
            "reviewBytes": total(.review),
            "unavailable": result.unavailable.map {
                ["ruleId": $0.rule.id, "reason": CLIText.reason($0.reason)] as [String: Any]
            },
            "skipped": result.skipped.map {
                ["path": $0.url.path(percentEncoded: false), "reason": $0.reason.rawValue] as [String: Any]
            },
        ]
    }

    static func finding(_ finding: Finding) -> [String: Any] {
        [
            "ruleId": finding.rule.id,
            "name": finding.rule.name,
            "category": finding.rule.category.rawValue,
            "tier": finding.rule.tier.rawValue,
            "bytes": finding.bytes,
            "preselected": finding.preselected,
            "lastUsed": orNull(finding.lastUsed.map(date)),
            "dataLoss": orNull(finding.dataLoss),
            "removal": finding.rule.remove.kind.rawValue,
            "items": finding.items.map {
                ["path": $0.url.path(percentEncoded: false), "bytes": $0.bytes, "note": orNull($0.note)] as [String: Any]
            },
        ]
    }

    /// The rules exactly as the catalog files hold them.
    static func rules(_ catalog: RuleCatalog) throws -> [String: Any] {
        let data = try JSONEncoder().encode(catalog.rules)
        return ["rules": try JSONSerialization.jsonObject(with: data)]
    }

    static func clean(_ summary: CLI.CleanSummary) -> [String: Any] {
        var document: [String: Any] = [
            "mode": summary.mode.rawValue,
            "actions": summary.plan.actions.map { action(for: $0, summary: summary) },
            "estimatedBytes": summary.plan.actions.reduce(Int64(0)) { $0 + $1.estimatedBytes },
            "losesData": !summary.dataLoss.isEmpty,
            "unavailableRuleIds": summary.unavailableRuleIDs,
            "notFoundRuleIds": summary.notFoundRuleIDs,
            "results": NSNull(),
            "freedNowBytes": NSNull(),
            "movedToTrashBytes": NSNull(),
        ]
        if let report = summary.report {
            document["results"] = report.results.map { result -> [String: Any] in
                var entry = action(for: result.action, summary: summary)
                switch result.outcome {
                case .done:
                    entry["outcome"] = report.dryRun ? "planned" : "done"
                    entry["reason"] = NSNull()
                case .refused(let reason):
                    entry["outcome"] = "refused"
                    entry["reason"] = reason.rawValue
                case .failed(let message):
                    entry["outcome"] = "failed"
                    entry["reason"] = message
                }
                entry["trashPath"] = orNull(result.trashURL?.path(percentEncoded: false))
                return entry
            }
            document["freedNowBytes"] = orNull(report.freedNow)
            document["movedToTrashBytes"] = report.movedToTrash
        }
        return document
    }

    private static func action(for action: CleanAction, summary: CLI.CleanSummary) -> [String: Any] {
        var entry: [String: Any] = [
            "ruleId": action.ruleID,
            "method": action.method.rawValue,
            "estimatedBytes": action.estimatedBytes,
            "dataLoss": orNull(summary.dataLoss[action.ruleID]),
            "note": orNull(summary.notes[action.id]),
            "path": NSNull(),
            "command": NSNull(),
        ]
        switch action.target {
        case .path(let url, _): entry["path"] = url.path(percentEncoded: false)
        case .command(let arguments): entry["command"] = arguments
        }
        return entry
    }

    static func orNull(_ value: Any?) -> Any {
        value ?? NSNull()
    }

    static func date(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}
