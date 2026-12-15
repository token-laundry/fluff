import Foundation
import Testing

@testable import FluffKit

@Suite struct AssistantSetupTests {
    @Test func commandNamesTheBinaryInsideTheApp() {
        let setup = AssistantSetup(executable: URL(fileURLWithPath: "/Applications/Fluff.app/Contents/Helpers/fluff"))
        #expect(setup.claudeCodeCommand == "claude mcp add --scope user fluff -- /Applications/Fluff.app/Contents/Helpers/fluff mcp")
    }

    @Test func aPathWithSpacesOrQuotesStaysOneShellWord() {
        let spaced = AssistantSetup(executable: URL(fileURLWithPath: "/Volumes/My Disk/Fluff.app/Contents/Helpers/fluff"))
        #expect(spaced.claudeCodeCommand == "claude mcp add --scope user fluff -- '/Volumes/My Disk/Fluff.app/Contents/Helpers/fluff' mcp")
        #expect(AssistantSetup.shellQuoted("it's") == #"'it'\''s'"#)
        #expect(AssistantSetup.shellQuoted("a;rm") == "'a;rm'")
        #expect(AssistantSetup.shellQuoted("") == "''")
    }

    @Test func jsonEntryIsValidAndRunsTheServer() throws {
        let setup = AssistantSetup(executable: URL(fileURLWithPath: "/Applications/Lint \"Trap\"/fluff"))
        let parsed = try #require(try JSONSerialization.jsonObject(with: Data(setup.jsonEntry.utf8)) as? [String: [String: Any]])
        #expect(parsed["fluff"]?["command"] as? String == "/Applications/Lint \"Trap\"/fluff")
        #expect(parsed["fluff"]?["args"] as? [String] == ["mcp"])
    }

    @Test func aBuildWithoutTheBinaryHasNoSetup() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("lt-assistant-\(UUID().uuidString)/Fluff.app")
        let helpers = app.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        #expect(AssistantSetup.bundled(in: app) == nil)

        let binary = helpers.appendingPathComponent("fluff")
        try Data("#!/bin/sh\n".utf8).write(to: binary)
        #expect(AssistantSetup.bundled(in: app) == nil, "a file that cannot be run does not count")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        #expect(AssistantSetup.bundled(in: app)?.executable.path == binary.path)
    }

    /// The binary inside the app finds the app's own rule catalog.
    @Test func theBundledBinaryFindsTheAppsRules() {
        let binary = URL(fileURLWithPath: "/Applications/Fluff.app/" + AssistantSetup.helperPath)
        let places = RuleCatalogLocation.candidates(executable: binary, bundleLocations: [], applicationFolders: [])
        #expect(places.contains { $0.path.hasPrefix("/Applications/Fluff.app/Contents/Resources/") })
    }
}
