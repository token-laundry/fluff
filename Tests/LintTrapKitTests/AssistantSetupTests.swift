import Foundation
import Testing

@testable import LintTrapKit

@Suite struct AssistantSetupTests {
    @Test func commandNamesTheBinaryInsideTheApp() {
        let setup = AssistantSetup(executable: URL(fileURLWithPath: "/Applications/LintTrap.app/Contents/Helpers/linttrap"))
        #expect(setup.claudeCodeCommand == "claude mcp add linttrap -- /Applications/LintTrap.app/Contents/Helpers/linttrap mcp")
    }

    @Test func aPathWithSpacesOrQuotesStaysOneShellWord() {
        let spaced = AssistantSetup(executable: URL(fileURLWithPath: "/Volumes/My Disk/LintTrap.app/Contents/Helpers/linttrap"))
        #expect(spaced.claudeCodeCommand == "claude mcp add linttrap -- '/Volumes/My Disk/LintTrap.app/Contents/Helpers/linttrap' mcp")
        #expect(AssistantSetup.shellQuoted("it's") == #"'it'\''s'"#)
        #expect(AssistantSetup.shellQuoted("a;rm") == "'a;rm'")
        #expect(AssistantSetup.shellQuoted("") == "''")
    }

    @Test func jsonEntryIsValidAndRunsTheServer() throws {
        let setup = AssistantSetup(executable: URL(fileURLWithPath: "/Applications/Lint \"Trap\"/linttrap"))
        let parsed = try #require(try JSONSerialization.jsonObject(with: Data(setup.jsonEntry.utf8)) as? [String: [String: Any]])
        #expect(parsed["linttrap"]?["command"] as? String == "/Applications/Lint \"Trap\"/linttrap")
        #expect(parsed["linttrap"]?["args"] as? [String] == ["mcp"])
    }

    @Test func aBuildWithoutTheBinaryHasNoSetup() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("lt-assistant-\(UUID().uuidString)/LintTrap.app")
        let helpers = app.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        #expect(AssistantSetup.bundled(in: app) == nil)

        let binary = helpers.appendingPathComponent("linttrap")
        try Data("#!/bin/sh\n".utf8).write(to: binary)
        #expect(AssistantSetup.bundled(in: app) == nil, "a file that cannot be run does not count")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        #expect(AssistantSetup.bundled(in: app)?.executable.path == binary.path)
    }

    /// The binary inside the app finds the app's own rule catalog.
    @Test func theBundledBinaryFindsTheAppsRules() {
        let binary = URL(fileURLWithPath: "/Applications/LintTrap.app/" + AssistantSetup.helperPath)
        let places = RuleCatalogLocation.candidates(executable: binary, bundleLocations: [], applicationFolders: [])
        #expect(places.contains { $0.path.hasPrefix("/Applications/LintTrap.app/Contents/Resources/") })
    }
}
