import Foundation
import Testing

@testable import FluffKit

/// `fluff clean` against the real executor over a fake home in a temporary directory.
@Suite struct CLICleanTests {
    private let cache = "Library/Caches/go-build/object"
    private let model = "Models/big.gguf"

    /// A fixture with one safe finding, one review finding and one data loss finding.
    private func fixture(runner: FakeRunner = FakeRunner()) throws -> CLIFixture {
        let f = try CLIFixture(runner: runner)
        f.findings = [
            try f.finding(CLIRules.safe, paths: [cache]),
            try f.finding(CLIRules.review, paths: [model]),
            try f.finding(CLIRules.volumes, bytes: 9_000_000_000),
        ]
        return f
    }

    // MARK: - Plan only

    @Test func withoutYesNothingChanges() async throws {
        let f = try fixture()
        let before = try f.files.snapshot()

        let (code, capture) = await f.run("clean", "--rule", "test.paths", "test.models", "test.volumes")

        #expect(code == 0)
        #expect(f.executions.calls.isEmpty, "the delete engine must not be started without --yes")
        #expect(try f.files.snapshot() == before)
        #expect(!f.files.exists(f.files.log.fileURL.path), "not even the action log is written")
        #expect(f.files.trash.calls.isEmpty)
        #expect(f.runner.calls.isEmpty)
        #expect(capture.out.contains("Plan: 3 actions"))
        #expect(capture.out.contains("Nothing was changed. Run again with --yes"))
    }

    @Test func fullAsksForAScanOfTheWholeHomeFolder() async throws {
        let quick = try fixture()
        _ = await quick.run("clean")
        #expect(quick.scans.calls == [false])

        let full = try fixture()
        _ = await full.run("clean", "--full")
        #expect(full.scans.calls == [true])
    }

    @Test func thePlanShowsMethodsHomeRelativePathsAndCommands() async throws {
        let f = try fixture()
        let (_, capture) = await f.run("clean", "--rule", "test.paths", "test.models", "test.volumes")
        #expect(capture.out.contains("~/Library/Caches/go-build/object"))
        #expect(capture.out.contains("~/Models/big.gguf"))
        #expect(capture.out.contains("tool volume prune"))
        #expect(!capture.out.contains(f.files.home.base), "paths below home are printed with ~")
        let lines = capture.out.components(separatedBy: "\n")
        #expect(lines.contains { $0.contains("delete") && $0.contains("test.paths") })
        #expect(lines.contains { $0.contains("trash") && $0.contains("test.models") })
        #expect(lines.contains { $0.contains("command") && $0.contains("test.volumes") })
    }

    @Test func withoutRulesOnlyPreselectedFindingsArePlanned() async throws {
        let f = try fixture()
        let (code, capture) = await f.run("clean")
        #expect(code == 0)
        #expect(capture.out.contains("Plan: 1 action,"))
        #expect(capture.out.contains("test.paths"))
        #expect(!capture.out.contains("test.models"))
        #expect(!capture.out.contains("test.volumes"))
    }

    @Test func yesWithoutRulesNeverGoesBeyondPreselected() async throws {
        let f = try fixture()
        let (code, _) = await f.run("clean", "--yes", "--accept-data-loss")
        #expect(code == 0)
        #expect(!f.files.exists(f.files.home.h(cache)))
        #expect(f.files.exists(f.files.home.h(model)), "a review finding is never cleaned unless named")
        #expect(f.runner.calls.isEmpty, "a data loss rule is never run unless named")
    }

    @Test func aSafeFindingThatIsNotPreselectedIsLeftOut() async throws {
        let f = try CLIFixture()
        f.findings = [try f.finding(CLIRules.safe, paths: [cache], preselected: false)]
        let (code, capture) = await f.run("clean", "--yes")
        #expect(code == 0)
        #expect(capture.out == "Nothing to clean.")
        #expect(f.executions.calls.isEmpty)
        #expect(f.files.exists(f.files.home.h(cache)))
    }

    @Test func anUnknownRuleIsAnErrorBeforeAnythingIsScanned() async throws {
        let f = try fixture()
        let (code, capture) = await f.run("clean", "--rule", "test.paths", "nope.rule", "--yes")
        #expect(code == 1)
        #expect(capture.err.contains("unknown rule 'nope.rule'"))
        #expect(f.scans.calls.isEmpty)
        #expect(f.executions.calls.isEmpty)
        #expect(f.files.exists(f.files.home.h(cache)))
    }

    @Test func aNamedRuleWithoutAFindingIsReported() async throws {
        let f = try CLIFixture()
        let (code, capture) = await f.run("clean", "--rule", "test.models", "--yes")
        #expect(code == 0)
        #expect(capture.out.contains("Nothing to clean."))
        #expect(capture.out.contains("Left out: test.models found nothing on this machine."))
        #expect(f.executions.calls.isEmpty)
    }

    // MARK: - Dry run

    @Test func dryRunChecksEverythingAndChangesNothing() async throws {
        let f = try fixture()
        let before = try f.files.snapshot()

        let (code, capture) = await f.run("clean", "--rule", "test.paths", "test.models", "test.volumes", "--dry-run")

        #expect(code == 0)
        #expect(f.executions.calls == [true])
        #expect(try f.files.snapshot() == before)
        #expect(f.files.trash.calls.isEmpty)
        #expect(f.runner.calls.isEmpty, "a dry run never runs a cleanup command")
        let entries = try f.files.log.entries()
        #expect(entries.count == 3)
        #expect(entries.allSatisfy { $0.dryRun && $0.result == .planned })
        #expect(capture.out.contains("would run"))
        #expect(capture.out.contains("Dry run. Nothing was changed."))
    }

    @Test func dryRunWinsOverYes() async throws {
        let f = try fixture()
        let (code, _) = await f.run("clean", "--yes", "--dry-run")
        #expect(code == 0)
        #expect(f.executions.calls == [true])
        #expect(f.files.exists(f.files.home.h(cache)))
    }

    // MARK: - Carrying out

    @Test func yesCarriesOutThePlan() async throws {
        let f = try fixture()
        let (code, capture) = await f.run("clean", "--rule", "test.paths", "test.models", "--yes")

        #expect(code == 0)
        #expect(f.executions.calls == [false])
        #expect(!f.files.exists(f.files.home.h(cache)))
        #expect(!f.files.exists(f.files.home.h(model)))
        #expect(f.files.trash.calls.count == 1, "the review rule goes to the Trash")
        #expect(try f.files.log.entries().map(\.result) == [.done, .done])
        #expect(capture.out.contains("Results:"))
        #expect(capture.out.contains("Freed now:"))
        #expect(capture.out.contains("In Trash, freed when you empty it:"))
    }

    // MARK: - Data loss

    @Test func thePlanPrintsTheDataLossText() async throws {
        let f = try fixture()
        let (code, capture) = await f.run("clean", "--rule", "test.volumes")
        #expect(code == 0)
        #expect(capture.out.contains("Loses data: Everything in the volumes is gone for good."))
        #expect(capture.out.contains("it also needs --accept-data-loss"))
        #expect(f.executions.calls.isEmpty)
    }

    @Test func yesAloneRefusesAPlanWithADataLossAction() async throws {
        let f = try fixture()
        let before = try f.files.snapshot()

        let (code, capture) = await f.run("clean", "--rule", "test.paths", "test.volumes", "--yes")

        #expect(code == 1)
        #expect(f.executions.calls.isEmpty, "nothing of the plan runs, not even its harmless actions")
        #expect(f.runner.calls.isEmpty)
        #expect(try f.files.snapshot() == before)
        #expect(!f.files.exists(f.files.log.fileURL.path))
        #expect(capture.out.contains("Loses data: Everything in the volumes is gone for good."))
        #expect(capture.err.contains("--accept-data-loss"))
        #expect(capture.err.contains("Nothing was changed"))
    }

    @Test func acceptDataLossAloneDoesNothing() async throws {
        let f = try fixture()
        let (code, _) = await f.run("clean", "--rule", "test.volumes", "--accept-data-loss")
        #expect(code == 0)
        #expect(f.executions.calls.isEmpty)
        #expect(f.runner.calls.isEmpty)
    }

    @Test func yesWithAcceptDataLossRunsTheCommand() async throws {
        let f = try fixture()
        let (code, _) = await f.run("clean", "--rule", "test.volumes", "--yes", "--accept-data-loss")
        #expect(code == 0)
        #expect(f.executions.calls == [false])
        #expect(f.runner.calls == [["tool", "volume", "prune"]])
    }

    // MARK: - Exit codes

    @Test func aGuardRefusalExitsWithTwo() async throws {
        let f = try CLIFixture()
        // Inside the denylist and outside the rule's roots: the guard must refuse it.
        f.findings = [try f.finding(CLIRules.safe, paths: ["Documents/thesis.txt", cache])]
        let (code, capture) = await f.run("clean", "--yes")
        #expect(code == 2)
        #expect(f.files.exists(f.files.home.h("Documents/thesis.txt")))
        #expect(!f.files.exists(f.files.home.h(cache)), "the run continues with the next action")
        #expect(capture.out.contains("refused ("))
    }

    @Test func aGuardRefusalInADryRunExitsWithTwo() async throws {
        let f = try CLIFixture()
        f.findings = [try f.finding(CLIRules.safe, paths: ["Documents/thesis.txt"])]
        let (code, _) = await f.run("clean", "--dry-run")
        #expect(code == 2)
    }

    @Test func aFailedActionExitsWithOneEvenNextToARefusal() async throws {
        let f = try CLIFixture(runner: FakeRunner(exitCode: 3))
        f.findings = [
            try f.finding(CLIRules.safe, paths: ["Documents/thesis.txt"]),
            try f.finding(CLIRules.volumes, bytes: 9_000_000_000),
        ]
        let (code, capture) = await f.run("clean", "--rule", "test.paths", "test.volumes", "--yes", "--accept-data-loss")
        #expect(code == 1)
        #expect(capture.out.contains("failed (tool exited with code 3)"))
    }

    @Test func exitCodeTable() {
        let action = CleanAction(ruleID: "r", method: .delete, target: .command(["tool"]), estimatedBytes: 0)
        func report(_ outcomes: ActionOutcome...) -> ExecutorReport {
            ExecutorReport(
                results: outcomes.map { ActionResult(action: action, outcome: $0) }, dryRun: false, freedNow: 0, movedToTrash: 0)
        }
        #expect(CLI.exitCode(for: nil) == 0)
        #expect(CLI.exitCode(for: report()) == 0)
        #expect(CLI.exitCode(for: report(.done, .done)) == 0)
        #expect(CLI.exitCode(for: report(.done, .refused(.denylisted))) == 2)
        #expect(CLI.exitCode(for: report(.refused(.denylisted), .failed("x"))) == 1)
        #expect(CLI.exitCode(for: report(.failed("x"))) == 1)
    }

    // MARK: - JSON

    @Test func planJSON() async throws {
        let f = try fixture()
        let (code, capture) = await f.run("clean", "--rule", "test.paths", "test.volumes", "--json")
        #expect(code == 0)
        let json = try capture.json()
        #expect(json["schemaVersion"] as? Int == 1)
        #expect(json["mode"] as? String == "plan")
        #expect(json["losesData"] as? Bool == true)
        #expect(json["results"] is NSNull)
        #expect(json["freedNowBytes"] is NSNull)
        let actions = try #require(json["actions"] as? [[String: Any]])
        #expect(actions.count == 2)
        #expect(actions[0]["method"] as? String == "delete")
        #expect(actions[0]["path"] as? String == f.files.home.h(cache))
        #expect(actions[0]["command"] is NSNull)
        #expect(actions[0]["dataLoss"] is NSNull)
        #expect(actions[1]["command"] as? [String] == ["tool", "volume", "prune"])
        #expect(actions[1]["path"] is NSNull)
        #expect(actions[1]["dataLoss"] as? String == CLIRules.volumes.dataLoss)
        #expect(f.executions.calls.isEmpty)
    }

    @Test func refusedAndRunJSON() async throws {
        let f = try fixture()
        let refused = await f.run("clean", "--rule", "test.volumes", "--yes", "--json")
        #expect(refused.code == 1)
        #expect(try refused.capture.json()["mode"] as? String == "refused")

        let run = await f.run("clean", "--rule", "test.paths", "--yes", "--json")
        #expect(run.code == 0)
        let json = try run.capture.json()
        #expect(json["mode"] as? String == "run")
        let results = try #require(json["results"] as? [[String: Any]])
        #expect(results.map { $0["outcome"] as? String } == ["done"])
        #expect(results[0]["reason"] is NSNull)
        #expect(json["movedToTrashBytes"] as? Int64 == 0)
        #expect(json["freedNowBytes"] is NSNumber)
    }
}
