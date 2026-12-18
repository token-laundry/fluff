import Foundation
import Testing

@testable import FluffKit

/// The prompt Fluff prepares about one finding.
@Suite struct AssistantPromptTests {
    typealias F = CleanUpFixtures

    @Test func itNamesTheFindingItsPathsAndForbidsRemoval() {
        let finding = F.finding("sample.cache", tier: .review, bytes: 3_000_000_000, items: 2, dataLoss: "The data is gone.")
        let text = AssistantPrompt.text(for: finding, home: F.home, grownBytes: 1_000_000_000)

        #expect(text.contains("Name of sample.cache (rule sample.cache, tier review)"))
        #expect(text.contains("Size at the last scan: \(ByteFormat.string(3_000_000_000))"))
        #expect(text.contains("Growth over the last week: \(ByteFormat.string(1_000_000_000))"))
        #expect(text.contains("What is lost for good, per Fluff: The data is gone."))
        #expect(text.contains("- ~/Library/Caches/sample.cache/item-0 (\(ByteFormat.string(1_500_000_000)))"))
        #expect(text.contains("Do not delete, move or change anything."))
        #expect(!text.contains(F.home.path), "paths are written with a tilde, never with the home folder")
        #expect(!text.contains("\u{2014}"))
    }

    @Test func growthAndDataLossAreLeftOutWhenUnknown() {
        let text = AssistantPrompt.text(for: F.finding("sample.cache"), home: F.home)
        #expect(!text.contains("Growth over"))
        #expect(!text.contains("lost for good"))
        #expect(text.contains("\nPath\n"))
        #expect(!AssistantPrompt.text(for: F.finding("sample.cache"), home: F.home, grownBytes: 0).contains("Growth over"))
    }

    @Test func aLongListIsCutAndSummedUp() {
        let count = AssistantPrompt.pathLimit + 5
        let finding = F.finding("sample.many", bytes: Int64(count) * 1_000_000, items: count)
        let text = AssistantPrompt.text(for: finding, home: F.home)
        #expect(text.components(separatedBy: "\n").filter { $0.hasPrefix("- ~/") }.count == AssistantPrompt.pathLimit)
        #expect(text.contains("- and 5 more, \(ByteFormat.string(5_000_000)) together"))
    }

    @Test func aCommandFindingNamesItsCommand() {
        let finding = F.finding(
            "sample.volumes", tier: .review, items: 0,
            remove: Removal(kind: .command, command: ["sample-container", "volume", "prune"]))
        let text = AssistantPrompt.text(for: finding, home: F.home)
        #expect(text.contains("Fluff would remove it by running: sample-container volume prune"))
        #expect(!text.contains("Paths"))
    }
}

/// The prompt about a file or folder picked in Explore.
@Suite struct AssistantPathPromptTests {
    private let home = CleanUpFixtures.home

    @Test func aFolderIsNamedWithItsLargestEntries() {
        let url = home.appendingPathComponent("work/app")
        let entries = (0..<(AssistantPrompt.entryLimit + 3)).map { (name: "entry-\($0)", bytes: Int64(1_000_000 * ($0 + 1))) } + [(name: "empty", bytes: 0)]
        let text = AssistantPrompt.text(forPath: url, bytes: 9_000_000_000, isDirectory: true, entries: entries, home: home)

        #expect(text.contains("- Folder: ~/work/app"))
        #expect(text.contains("Size at the last scan: \(ByteFormat.string(9_000_000_000))"))
        #expect(text.contains("No cleanup rule of Fluff covers it"))
        let listed = text.components(separatedBy: "\n").filter { $0.hasPrefix("- entry-") }
        #expect(listed.count == AssistantPrompt.entryLimit)
        #expect(listed.first?.hasPrefix("- entry-\(AssistantPrompt.entryLimit + 2) ") == true, "largest first")
        #expect(text.contains("- and 3 more, \(ByteFormat.string(6_000_000)) together"))
        #expect(!text.contains("empty"))
        #expect(text.contains("Do not delete, move or change anything."))
        #expect(!text.contains(home.path))
    }

    @Test func aFileAndARuleMatchAreSaidAsSuch() {
        let url = home.appendingPathComponent("Movies/recording.mov")
        let text = AssistantPrompt.text(forPath: url, bytes: 100, isDirectory: false, matchedRule: "Sample rule", home: home)
        #expect(text.contains("- File: ~/Movies/recording.mov"))
        #expect(text.contains("A cleanup rule of Fluff covers it: Sample rule"))
        #expect(!text.contains("Largest entries"))
        #expect(text.contains("inside this file"))
    }
}
