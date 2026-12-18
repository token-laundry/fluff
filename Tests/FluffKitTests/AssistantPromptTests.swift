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
