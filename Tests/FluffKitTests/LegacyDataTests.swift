import Foundation
import Testing
@testable import FluffKit

@Suite struct LegacyDataTests {
    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("fluff-legacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    private func write(_ text: String, to relative: String, in home: URL) throws {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: url)
    }

    private func read(_ relative: String, in home: URL) -> String? {
        (try? Data(contentsOf: home.appendingPathComponent(relative)))
            .flatMap { String(data: $0, encoding: .utf8) }
    }

    @Test func oldFoldersBecomeTheNewOnes() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("history", to: "Library/Application Support/LintTrap/history.jsonl", in: home)
        try write("log", to: "Library/Logs/LintTrap/actions.jsonl", in: home)

        let carried = LegacyData.carryOver(home: home)

        #expect(carried.count == 2)
        #expect(read("Library/Application Support/Fluff/history.jsonl", in: home) == "history")
        #expect(read("Library/Logs/Fluff/actions.jsonl", in: home) == "log")
        #expect(!FileManager.default.fileExists(
            atPath: home.appendingPathComponent("Library/Application Support/LintTrap").path
        ))
    }

    @Test func anExistingNewFolderIsLeftAlone() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("old", to: "Library/Application Support/LintTrap/history.jsonl", in: home)
        try write("new", to: "Library/Application Support/Fluff/history.jsonl", in: home)

        let carried = LegacyData.carryOver(home: home)

        #expect(carried.isEmpty)
        #expect(read("Library/Application Support/Fluff/history.jsonl", in: home) == "new")
        #expect(read("Library/Application Support/LintTrap/history.jsonl", in: home) == "old")
    }

    @Test func nothingToCarryOverIsNotAnError() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(LegacyData.carryOver(home: home).isEmpty)
        #expect(LegacyData.carryOver(home: home).isEmpty)
    }

    @Test func theGuardStillProtectsTheOldFolders() {
        for folder in LegacyData.folders {
            #expect(GuardDenylist.ownData.contains(folder))
        }
    }
}
