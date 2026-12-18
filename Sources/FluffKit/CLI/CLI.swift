import Foundation

/// The `fluff` command line. Reads only, except `clean --yes`.
public enum CLI {
    /// Version of the JSON output. Raised when a field changes meaning or goes away.
    public static let schemaVersion = 1

    /// Runs one command line and returns the exit code. `arguments` is without the program name.
    public static func run(arguments: [String], environment: CLIEnvironment, output: CLIOutput) async -> Int32 {
        let command: CLICommand
        do {
            command = try CLIParser.parse(arguments)
        } catch {
            output.err("fluff: \(error.message)")
            output.err("")
            output.err(CLIParser.usage)
            return CLIExitCode.error
        }

        do {
            switch command {
            case .help:
                output.out("fluff \(FluffVersion.current)")
                output.out("")
                output.out(CLIParser.usage)
                return CLIExitCode.ok
            case .version:
                output.out(FluffVersion.current)
                return CLIExitCode.ok
            case .record:
                switch await environment.record() {
                case .recorded(let rules):
                    output.out("Recorded today: free space and \(rules) \(rules == 1 ? "rule" : "rules") with findings.")
                    return CLIExitCode.ok
                case .notDue:
                    output.out("Nothing to do: today is already recorded, or the last try was less than an hour ago.")
                    return CLIExitCode.ok
                case .incomplete:
                    output.err("The scan did not finish. Only the free space was noted.")
                    return CLIExitCode.error
                }
            case .status(let json):
                let report = try await environment.health()
                if json {
                    output.out(CLIJSON.string(CLIJSON.status(report)))
                } else {
                    CLIText.status(report).forEach(output.out)
                }
                return CLIExitCode.ok
            case .scan(let full, let json):
                let result = try await environment.scan(full)
                if json {
                    output.out(CLIJSON.string(CLIJSON.scan(result, full: full)))
                } else {
                    CLIText.scan(result, full: full, home: environment.home).forEach(output.out)
                }
                return CLIExitCode.ok
            case .rules(let json):
                let catalog = try environment.catalog()
                if json {
                    output.out(CLIJSON.string(try CLIJSON.rules(catalog)))
                } else {
                    CLIText.rules(catalog).forEach(output.out)
                }
                return CLIExitCode.ok
            case .clean(let options):
                return try await clean(options, environment: environment, output: output)
            case .largeFiles(let options):
                let report = try await largeFiles(options, environment: environment)
                if options.json {
                    output.out(CLIJSON.string(CLIJSON.largeFiles(report)))
                } else {
                    CLIText.largeFiles(report, home: environment.home).forEach(output.out)
                }
                return CLIExitCode.ok
            case .duplicates(let options):
                let report = try await duplicates(options, environment: environment)
                if options.json {
                    output.out(CLIJSON.string(CLIJSON.duplicates(report)))
                } else {
                    CLIText.duplicates(report, home: environment.home).forEach(output.out)
                }
                return CLIExitCode.ok
            case .mcp:
                await MCPServer(environment: environment).serve(
                    readLine: { readLine(strippingNewline: true) }, write: output.out)
                return CLIExitCode.ok
            }
        } catch {
            output.err("fluff: \(error)")
            return CLIExitCode.error
        }
    }

    // MARK: - clean

    /// What `clean` did with the plan.
    enum CleanMode: String {
        /// Printed only. The delete engine was not started.
        case plan
        /// Checked by the delete engine without changing anything.
        case dryRun
        /// Carried out.
        case run
        /// Not started: the plan loses data and `--accept-data-loss` was not given.
        case refused
    }

    /// Everything `clean` learned, for either output format.
    struct CleanSummary {
        var mode: CleanMode
        var plan: CleanPlan
        /// Rule id to its `dataLoss` text, for the rules in the plan that have one.
        var dataLoss: [String: String]
        /// Action id to what the scan noted about that one item, such as a worktree with ignored files.
        var notes: [UUID: String] = [:]
        /// Selected rules that produced no action, for example a missing tool without fallback.
        var unavailableRuleIDs: [String]
        /// Rules named with `--rule` that found nothing on this machine.
        var notFoundRuleIDs: [String]
        /// Whether the plan comes from a scan of the whole home folder.
        var fullScan = false
        var report: ExecutorReport?
    }

    /// The plan for the named rules, or for what a scan pre-selects when none is named.
    /// Scans and reads only. The delete engine is not started.
    static func planSummary(_ options: CLICleanOptions, environment: CLIEnvironment) async throws -> (summary: CleanSummary, built: ExecutorPlanBuilder.Output) {
        let catalog = try environment.catalog()
        let unknown = options.ruleIDs.filter { catalog.rule(id: $0) == nil }
        guard unknown.isEmpty else {
            throw CLIError("unknown rule \(unknown.map { "'\($0)'" }.joined(separator: ", ")). `fluff rules` lists the ids.")
        }

        let findings = try await environment.scan(options.full).findings
        let selected: [Finding]
        var notFound: [String] = []
        if options.ruleIDs.isEmpty {
            // Never more than the scan pre-selects. Review and data loss rules must be named.
            selected = findings.filter(\.preselected)
        } else {
            selected = options.ruleIDs.compactMap { id in findings.first { $0.rule.id == id } }
            notFound = options.ruleIDs.filter { id in !findings.contains { $0.rule.id == id } }
        }

        let built = environment.plan(selected)
        let plannedRules = Set(built.plan.actions.map(\.ruleID))
        var dataLoss: [String: String] = [:]
        for finding in selected where plannedRules.contains(finding.rule.id) {
            if let text = finding.dataLoss { dataLoss[finding.rule.id] = text }
        }
        var summary = CleanSummary(
            mode: .plan,
            plan: built.plan,
            dataLoss: dataLoss,
            unavailableRuleIDs: built.unavailableRuleIDs,
            notFoundRuleIDs: notFound,
            report: nil
        )
        summary.fullScan = options.full
        for action in built.plan.actions {
            if let note = selected.lazy.filter({ $0.rule.id == action.ruleID }).compactMap({ $0.note(for: action) }).first {
                summary.notes[action.id] = note
            }
        }

        return (summary, built)
    }

    private static func clean(_ options: CLICleanOptions, environment: CLIEnvironment, output: CLIOutput) async throws -> Int32 {
        var (summary, built) = try await planSummary(options, environment: environment)
        let dataLoss = summary.dataLoss
        if !built.plan.actions.isEmpty {
            if options.dryRun {
                summary.mode = .dryRun
                summary.report = await environment.execute(built.plan, true)
            } else if options.yes {
                if !dataLoss.isEmpty && !options.acceptDataLoss {
                    summary.mode = .refused
                } else {
                    summary.mode = .run
                    summary.report = await environment.execute(built.plan, false)
                }
            }
        }

        if options.json {
            output.out(CLIJSON.string(CLIJSON.clean(summary)))
        } else {
            CLIText.clean(summary, home: environment.home).forEach(output.out)
        }
        if summary.mode == .refused {
            output.err(
                "fluff: refused. This plan loses data for good. Read the plan, then add --accept-data-loss to --yes. Nothing was changed."
            )
            return CLIExitCode.error
        }
        return exitCode(for: summary.report)
    }

    /// 1 when an action failed, otherwise 2 when the guard refused one, otherwise 0.
    static func exitCode(for report: ExecutorReport?) -> Int32 {
        guard let report else { return CLIExitCode.ok }
        var refused = false
        for result in report.results {
            switch result.outcome {
            case .failed: return CLIExitCode.error
            case .refused: refused = true
            case .done: break
            }
        }
        return refused ? CLIExitCode.refused : CLIExitCode.ok
    }
}
