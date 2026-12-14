import Foundation
import Testing

@testable import FluffKit

@Suite struct CLICommandTests {
    // MARK: - Help, version, usage

    @Test func versionPrintsOnlyTheVersion() async throws {
        let (code, capture) = try await CLIFixture().run("--version")
        #expect(code == 0)
        #expect(capture.out == FluffVersion.current)
        #expect(capture.err.isEmpty)
    }

    @Test func helpListsEveryCommand() async throws {
        let (code, capture) = try await CLIFixture().run()
        #expect(code == 0)
        for word in ["status", "scan", "rules", "clean", "--accept-data-loss", "--dry-run", "Exit codes"] {
            #expect(capture.out.contains(word))
        }
    }

    @Test func usageErrorExitsWithOneAndPrintsUsageToStandardError() async throws {
        let f = try CLIFixture()
        let (code, capture) = await f.run("clean", "--force")
        #expect(code == 1)
        #expect(capture.out.isEmpty)
        #expect(capture.err.contains("unknown option '--force' for clean"))
        #expect(capture.err.contains("Usage:"))
        #expect(f.scans.calls.isEmpty)
    }

    // MARK: - status

    @Test func statusText() async throws {
        let f = try CLIFixture()
        f.health = .success(CLIFixture.report(forecastDays: 40))
        let (code, capture) = await f.run("status")
        #expect(code == 0)
        #expect(capture.out.contains("State:      tight"))
        #expect(capture.out.contains("Free:       60.0 GB of 500 GB"))
        #expect(capture.out.contains("Forecast:   full in about 40 days"))
        #expect(capture.out.contains("SMART:      verified"))
        #expect(capture.out.contains("+3.1 GB  Test cache  test.paths"))
        #expect(!capture.out.contains("Back up now"))
    }

    @Test func statusWarnsAboutAFailingDisk() async throws {
        let f = try CLIFixture()
        f.health = .success(CLIFixture.report(smart: .failing))
        let (_, capture) = await f.run("status")
        #expect(capture.out.contains("Back up now"))
        #expect(capture.out.contains("Forecast:   none"))
    }

    @Test func statusJSON() async throws {
        let (code, capture) = try await CLIFixture().run("status", "--json")
        #expect(code == 0)
        let json = try capture.json()
        #expect(json["schemaVersion"] as? Int == 1)
        #expect(json["state"] as? String == "tight")
        #expect(json["totalBytes"] as? Int64 == 500_000_000_000)
        #expect(json["freeBytes"] as? Int64 == 60_000_000_000)
        #expect(json["purgeableBytes"] as? Int64 == 2_000_000_000)
        #expect(json["forecastDays"] is NSNull, "an absent value is null, never left out")
        #expect(json["smart"] as? String == "verified")
        #expect(json["localSnapshotCount"] as? Int == 2)
        let growers = try #require(json["topGrowers"] as? [[String: Any]])
        #expect(growers.first?["id"] as? String == "test.paths")
        #expect(growers.first?["grownBytes"] as? Int64 == 3_100_000_000)
        #expect(Set(json.keys) == [
            "schemaVersion", "state", "totalBytes", "freeBytes", "purgeableBytes", "forecastDays", "smart",
            "localSnapshotCount", "topGrowers", "trends",
        ])
    }

    @Test func aFailingReportExitsWithOne() async throws {
        let f = try CLIFixture()
        f.health = .failure(TestFailure())
        let (code, capture) = await f.run("status")
        #expect(code == 1)
        #expect(capture.out.isEmpty)
        #expect(capture.err.hasPrefix("fluff: "))
    }

    // MARK: - scan

    @Test func scanTextListsSafeFirstWithTotals() async throws {
        let f = try CLIFixture()
        f.findings = [
            try f.finding(CLIRules.volumes, bytes: 9_000_000_000),
            try f.finding(CLIRules.review, paths: ["Models/a"], bytes: 4_000_000_000),
            try f.finding(CLIRules.safe, paths: ["Library/Caches/go-build/x"], bytes: 1_500_000),
        ]
        f.unavailable = [UnavailableRule(rule: CLIRules.volumes, reason: .toolMissing("tool"))]
        let (code, capture) = await f.run("scan")
        #expect(code == 0)
        #expect(f.scans.calls == [false])
        let lines = capture.out.components(separatedBy: "\n")
        #expect(lines[0] == "Findings (quick scan):")
        #expect(lines[3].contains("safe") && lines[3].contains("test.paths") && lines[3].contains("1.5 MB"))
        #expect(lines[4].contains("review") && lines[4].contains("test.volumes") && lines[4].hasSuffix("loses data"))
        #expect(lines[5].contains("test.models") && lines[5].contains("4.0 GB"))
        #expect(capture.out.contains("Safe:   1.5 MB in 1 finding"))
        #expect(capture.out.contains("Review: 13.0 GB in 2 findings"))
        #expect(capture.out.contains("test.volumes  tool is not installed"))
    }

    @Test func scanPassesFullThrough() async throws {
        let f = try CLIFixture()
        let (code, capture) = await f.run("scan", "--full")
        #expect(code == 0)
        #expect(f.scans.calls == [true])
        #expect(capture.out == "No findings (full scan).")
    }

    @Test func scanJSON() async throws {
        let f = try CLIFixture()
        f.findings = [
            try f.finding(CLIRules.volumes, bytes: 9_000_000_000),
            try f.finding(CLIRules.safe, paths: ["Library/Caches/go-build/x"], bytes: 1_500_000),
        ]
        let (code, capture) = await f.run("scan", "--json")
        #expect(code == 0)
        let json = try capture.json()
        #expect(json["schemaVersion"] as? Int == 1)
        #expect(json["mode"] as? String == "quick")
        #expect(json["safeBytes"] as? Int64 == 1_500_000)
        #expect(json["reviewBytes"] as? Int64 == 9_000_000_000)
        let findings = try #require(json["findings"] as? [[String: Any]])
        #expect(findings.map { $0["ruleId"] as? String } == ["test.paths", "test.volumes"])
        #expect(findings[0]["tier"] as? String == "safe")
        #expect(findings[0]["preselected"] as? Bool == true)
        #expect(findings[0]["dataLoss"] is NSNull)
        #expect(findings[0]["lastUsed"] is NSNull)
        let items = try #require(findings[0]["items"] as? [[String: Any]])
        #expect(items.first?["path"] as? String == f.files.home.h("Library/Caches/go-build/x"))
        #expect(items.first?["bytes"] as? Int64 == 1_500_000)
        #expect(findings[1]["preselected"] as? Bool == false)
        #expect(findings[1]["dataLoss"] as? String == CLIRules.volumes.dataLoss)
        #expect(findings[1]["removal"] as? String == "command")
        #expect(Set(findings[0].keys) == [
            "ruleId", "name", "category", "tier", "bytes", "preselected", "lastUsed", "dataLoss", "removal", "items",
        ])
    }

    // MARK: - rules

    @Test func rulesText() async throws {
        let (code, capture) = try await CLIFixture().run("rules")
        #expect(code == 0)
        let lines = capture.out.components(separatedBy: "\n")
        #expect(lines[0].hasPrefix("  ID"))
        #expect(lines.contains { $0.contains("test.volumes") && $0.contains("review") && $0.hasSuffix("loses data") })
        #expect(lines.contains { $0.contains("test.paths") && $0.contains("safe") && $0.contains("delete") })
        #expect(lines.last == "3 rules")
    }

    @Test func rulesJSON() async throws {
        let (code, capture) = try await CLIFixture().run("rules", "--json")
        #expect(code == 0)
        let json = try capture.json()
        #expect(json["schemaVersion"] as? Int == 1)
        let rules = try #require(json["rules"] as? [[String: Any]])
        #expect(rules.map { $0["id"] as? String } == ["test.models", "test.paths", "test.volumes"])
        #expect(rules[2]["dataLoss"] as? String == CLIRules.volumes.dataLoss)
    }

    @Test func theBundledCatalogPrints() async throws {
        let capture = CLICapture()
        var environment = try CLIFixture().environment()
        environment.catalog = { try RuleCatalog.bundled() }
        let code = await CLI.run(arguments: ["rules"], environment: environment, output: capture.output)
        #expect(code == 0)
        #expect(capture.out.contains("docker.unused-volumes"))
    }
}
