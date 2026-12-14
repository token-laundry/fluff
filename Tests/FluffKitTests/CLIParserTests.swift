import Foundation
import Testing

@testable import FluffKit

@Suite struct CLIParserTests {
    private func parse(_ arguments: String...) throws -> CLICommand {
        try CLIParser.parse(arguments)
    }

    private func message(_ arguments: String...) -> String? {
        do {
            _ = try CLIParser.parse(arguments)
            return nil
        } catch {
            return error.message
        }
    }

    @Test func helpAndVersion() throws {
        #expect(try parse() == .help)
        #expect(try parse("--help") == .help)
        #expect(try parse("-h") == .help)
        #expect(try parse("help") == .help)
        #expect(try parse("clean", "--yes", "--help") == .help)
        #expect(try parse("--version") == .version)
        #expect(try parse("-v") == .version)
    }

    @Test func readOnlyCommands() throws {
        #expect(try parse("status") == .status(json: false))
        #expect(try parse("status", "--json") == .status(json: true))
        #expect(try parse("scan") == .scan(full: false, json: false))
        #expect(try parse("scan", "--json", "--full") == .scan(full: true, json: true))
        #expect(try parse("rules") == .rules(json: false))
        #expect(try parse("rules", "--json") == .rules(json: true))
    }

    @Test func cleanDefaultsToAPlanOfPreselectedFindings() throws {
        #expect(try parse("clean") == .clean(CLICleanOptions()))
        let options = CLICleanOptions()
        #expect(!options.yes && !options.dryRun && !options.acceptDataLoss && options.ruleIDs.isEmpty)
    }

    @Test func cleanRuleForms() throws {
        let expected = CLICommand.clean(CLICleanOptions(ruleIDs: ["a.one", "b.two"]))
        #expect(try parse("clean", "--rule", "a.one", "--rule", "b.two") == expected)
        #expect(try parse("clean", "--rule", "a.one", "b.two") == expected)
        #expect(try parse("clean", "--rule=a.one", "--rule=b.two") == expected)
        #expect(try parse("clean", "--rule", "a.one", "b.two", "a.one") == expected)
    }

    @Test func cleanFlags() throws {
        #expect(
            try parse("clean", "--rule", "a.one", "--yes", "--accept-data-loss", "--dry-run", "--json")
                == .clean(CLICleanOptions(ruleIDs: ["a.one"], yes: true, dryRun: true, acceptDataLoss: true, json: true)))
        #expect(try parse("clean", "--yes") == .clean(CLICleanOptions(yes: true)))
        #expect(try parse("mcp") == .mcp)
        #expect(throws: CLIUsageError.self) { try parse("mcp", "--port", "1") }
        #expect(try parse("clean", "--full", "--rule", "a.one") == .clean(CLICleanOptions(ruleIDs: ["a.one"], full: true)))
    }

    @Test func usageErrors() {
        #expect(message("purge") == "unknown command 'purge'")
        #expect(message("--yes") == "unknown option '--yes'")
        #expect(message("status", "--full") == "unknown option '--full' for status")
        #expect(message("scan", "home") == "unexpected argument 'home' for scan")
        #expect(message("rules", "--yes") == "unknown option '--yes' for rules")
        #expect(message("clean", "--rule") == "--rule needs a rule id")
        #expect(message("clean", "--rule", "--yes") == "--rule needs a rule id")
        #expect(message("clean", "--rule=") == "--rule needs a rule id")
        #expect(message("clean", "a.one") == "unexpected argument 'a.one' for clean")
        #expect(message("clean", "--force") == "unknown option '--force' for clean")
        // No abbreviations: a typo must never turn into --yes.
        #expect(message("clean", "-y") == "unknown option '-y' for clean")
    }
}
