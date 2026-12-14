import Foundation
import Testing

@testable import FluffKit

@Suite struct CommandMatcherTests {
    let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
    var emptyTree: SizeTree { TreeBuilder.tree(TreeBuilder.dir(home, bytes: 0)) }

    private func evaluate(_ rule: Rule, _ answers: [[String]: FakeRunner.Answer]) async throws -> RuleEvaluation {
        let engine = RuleEngine(
            catalog: try RuleCatalog(rules: [rule]), home: home, sizer: EmptySizer(), runner: FakeRunner(answers))
        return await engine.evaluate(emptyTree)
    }

    @Test func sizeFromPlainOutput() async throws {
        let rule = RuleFixtures.commandRule()
        let result = try await evaluate(rule, [["tool", "size"]: .output(CommandOutput(exitCode: 0, stdout: "1.5GB\n"))])
        let finding = try #require(result.findings.first)
        #expect(finding.bytes == 1_500_000_000)
        #expect(finding.items.isEmpty)
        #expect(finding.preselected == false)
        #expect(result.unavailable.isEmpty)
    }

    @Test func sizeFromLabelledLine() async throws {
        let rule = RuleFixtures.commandRule(sizeField: "Total")
        let stdout = "ID   SIZE\nabc  10MB\nReclaimable: 3GB\nTotal:  4.5 GB\n"
        let result = try await evaluate(rule, [["tool", "size"]: .output(CommandOutput(exitCode: 0, stdout: stdout))])
        #expect(result.findings.first?.bytes == 4_500_000_000)
    }

    @Test func toolMissingMakesTheRuleUnavailable() async throws {
        let rule = RuleFixtures.commandRule()
        let result = try await evaluate(rule, [["tool", "size"]: .error(.toolNotFound("tool"))])
        #expect(result.findings.isEmpty)
        #expect(result.unavailable == [UnavailableRule(rule: rule, reason: .toolMissing("tool"))])
    }

    @Test func failingCommandMakesTheRuleUnavailable() async throws {
        let rule = RuleFixtures.commandRule()
        let result = try await evaluate(rule, [["tool", "size"]: .output(CommandOutput(exitCode: 1, stdout: ""))])
        #expect(result.unavailable.first?.reason == .commandFailed(exitCode: 1))
    }

    @Test func unparsableOutputMakesTheRuleUnavailable() async throws {
        let rule = RuleFixtures.commandRule(sizeField: "Total")
        let result = try await evaluate(rule, [["tool", "size"]: .output(CommandOutput(exitCode: 0, stdout: "nothing here"))])
        #expect(result.unavailable.first?.reason == .unparsableOutput)
    }

    @Test func zeroOrSmallSizesAreNotFindings() async throws {
        let zero = try await evaluate(
            RuleFixtures.commandRule(), [["tool", "size"]: .output(CommandOutput(exitCode: 0, stdout: "0B"))])
        #expect(zero.findings.isEmpty)
        #expect(zero.unavailable.isEmpty)

        let small = try await evaluate(
            RuleFixtures.commandRule(minSize: "1GB"), [["tool", "size"]: .output(CommandOutput(exitCode: 0, stdout: "999MB"))])
        #expect(small.findings.isEmpty)
    }

    @Test func ignoredRuleIsNotRun() async throws {
        let rule = RuleFixtures.commandRule()
        let engine = RuleEngine(
            catalog: try RuleCatalog(rules: [rule]), ignore: IgnoreList(rules: [rule.id], paths: []), home: home,
            sizer: EmptySizer(), runner: FakeRunner([:]))
        let result = await engine.evaluate(emptyTree)
        #expect(result.findings.isEmpty)
        #expect(result.unavailable.isEmpty)
    }

    // MARK: parser

    static let dockerOutput = """
        {"Active":"14","Reclaimable":"13.37GB (52%)","Size":"25.25GB","TotalCount":"56","Type":"Images"}
        {"Active":"26","Reclaimable":"3.625MB (3%)","Size":"97.39MB","TotalCount":"44","Type":"Containers"}
        {"Active":"0","Reclaimable":"3.972GB","Size":"15.98GB","TotalCount":"392","Type":"Build Cache"}
        """

    @Test func parsesJSONLinesWithFilter() {
        #expect(
            CommandSizeParser.size(in: Self.dockerOutput, field: "Reclaimable", filter: ["Type": "Build Cache"])
                == 3_972_000_000)
        #expect(CommandSizeParser.size(in: Self.dockerOutput, field: "Size", filter: ["Type": "Images"]) == 25_250_000_000)
    }

    @Test func sumsEverySelectedObject() {
        let expected: Int64 = 25_250_000_000 + 97_390_000 + 15_980_000_000
        let actual = CommandSizeParser.size(in: Self.dockerOutput, field: "Size", filter: nil)
        #expect(actual == expected, "actual \(String(describing: actual))")
    }

    @Test func parsesJSONArraysAndNumbers() {
        let output = #"[{"name":"a","bytes":100},{"name":"b","bytes":250}]"#
        #expect(CommandSizeParser.size(in: output, field: "bytes", filter: ["name": "b"]) == 250)
        let pretty = "{\n  \"total\": \"2KiB\"\n}"
        #expect(CommandSizeParser.size(in: pretty, field: "total", filter: nil) == 2048)
    }

    @Test func jsonWithoutAMatchOrFieldIsUnparsable() {
        #expect(CommandSizeParser.size(in: Self.dockerOutput, field: "Reclaimable", filter: ["Type": "Nope"]) == nil)
        #expect(CommandSizeParser.size(in: Self.dockerOutput, field: "Missing", filter: nil) == nil)
        #expect(CommandSizeParser.size(in: Self.dockerOutput, field: nil, filter: nil) == nil)
    }

    // MARK: real runner, harmless commands only

    @Test func processRunnerRunsWithoutAShell() async throws {
        let runner = ProcessCommandRunner()
        let output = try await runner.runInBackground(Command(.tool("echo"), arguments: ["12MB", "$HOME", "; true"]))
        #expect(output.exitCode == 0)
        #expect(output.stdout == "12MB $HOME ; true\n")
    }

    @Test func processRunnerReportsMissingTools() async {
        let runner = ProcessCommandRunner()
        await #expect(throws: CommandRunnerError.toolNotFound("fluff-no-such-tool")) {
            try await runner.runInBackground(Command(.tool("fluff-no-such-tool")))
        }
        await #expect(throws: CommandRunnerError.toolNotFound("/bin/echo")) {
            try await runner.runInBackground(Command(.tool("/bin/echo"), arguments: ["hi"]))
        }
    }

    @Test func processRunnerUsesOnlyItsSearchDirectories() {
        let runner = ProcessCommandRunner(searchDirectories: [])
        #expect(runner.executable(for: "echo") == nil)
        #expect(ProcessCommandRunner().executable(for: "echo") != nil)
    }

    @Test func processRunnerReportsExitCodesAndTimeouts() async throws {
        let output = try await ProcessCommandRunner().runInBackground(Command(.tool("false")))
        #expect(output.exitCode != 0)
        await #expect(throws: CommandRunnerError.timedOut) {
            try await ProcessCommandRunner().runInBackground(Command(.path("/bin/sleep"), arguments: ["5"], timeout: 0.2))
        }
    }
}
