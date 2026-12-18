import Foundation
import Testing

@testable import FluffKit

/// A prober that answers from a table and records what it was asked. Touches no file.
private final class StubDirectoryProbe: DirectoryProbing, @unchecked Sendable {
    let answers: [String: DirectoryProbeOutcome]
    private(set) var probed: [String] = []

    init(_ answers: [String: DirectoryProbeOutcome]) {
        self.answers = answers
    }

    func probe(_ directory: URL) -> DirectoryProbeOutcome {
        probed.append(directory.lastPathComponent)
        return answers[directory.lastPathComponent] ?? .missing
    }
}

@Suite struct FullDiskAccessDecisionTests {
    @Test func oneReadableLocationMeansGranted() {
        #expect(FullDiskAccessCheck.decide([.denied, .readable, .missing]) == .granted)
    }

    @Test func deniedWithoutAnyReadableMeansNotGranted() {
        #expect(FullDiskAccessCheck.decide([.denied, .missing, .failed(EIO)]) == .notGranted)
    }

    @Test func onlyMissingOrOtherErrorsMeansUnknown() {
        #expect(FullDiskAccessCheck.decide([.missing, .failed(EIO)]) == .unknown)
        #expect(FullDiskAccessCheck.decide([]) == .unknown)
    }

    @Test func defaultLocationsAreSafariMailMessagesUnderLibrary() {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let paths = FullDiskAccessCheck.defaultLocations(home: home).map(\.path)
        #expect(paths == [
            "/Users/example/Library/Safari",
            "/Users/example/Library/Mail",
            "/Users/example/Library/Messages",
        ])
    }

    @Test func defaultLocationsAvoidFoldersThatPrompt() {
        let paths = FullDiskAccessCheck.defaultLocations().map(\.path)
        for prompting in ["/Desktop", "/Documents", "/Downloads", "/Containers", "/Volumes"] {
            #expect(!paths.contains { $0.contains(prompting) })
        }
    }

    @Test func checkProbesEveryLocationAndDecides() {
        let stub = StubDirectoryProbe(["Safari": .denied, "Mail": .readable])
        let check = FullDiskAccessCheck(
            locations: FullDiskAccessCheck.defaultLocations(home: URL(fileURLWithPath: "/Users/example")),
            prober: stub
        )
        #expect(check.status() == .granted)
        #expect(stub.probed == ["Safari", "Mail", "Messages"])
    }

    @Test func checkReportsNotGrantedWhenAllDenied() {
        let stub = StubDirectoryProbe(["Safari": .denied, "Mail": .denied, "Messages": .missing])
        let check = FullDiskAccessCheck(
            locations: FullDiskAccessCheck.defaultLocations(home: URL(fileURLWithPath: "/Users/example")),
            prober: stub
        )
        #expect(check.status() == .notGranted)
    }

    @Test func settingsLinkPointsAtFullDiskAccessPane() {
        let url = FullDiskAccessSettings.url
        #expect(url.scheme == "x-apple.systempreferences")
        #expect(url.absoluteString.hasSuffix("?Privacy_AllFiles"))
    }
}

@Suite struct ReadOnlyDirectoryProbeTests {
    /// A fresh directory under the temporary directory. Tests only create inside it.
    private func temporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FluffProbeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func readableDirectory() throws {
        let dir = try temporaryDirectory()
        try Data("x".utf8).write(to: dir.appendingPathComponent("file"))
        #expect(ReadOnlyDirectoryProbe().probe(dir) == .readable)
    }

    @Test func emptyDirectoryIsReadable() throws {
        let dir = try temporaryDirectory()
        #expect(ReadOnlyDirectoryProbe().probe(dir) == .readable)
    }

    @Test func missingDirectory() throws {
        let dir = try temporaryDirectory().appendingPathComponent("absent", isDirectory: true)
        #expect(ReadOnlyDirectoryProbe().probe(dir) == .missing)
    }

    @Test func fileIsNotADirectory() throws {
        let file = try temporaryDirectory().appendingPathComponent("file")
        try Data("x".utf8).write(to: file)
        #expect(ReadOnlyDirectoryProbe().probe(file) == .failed(ENOTDIR))
    }

    @Test func unreadableDirectoryIsDenied() throws {
        let dir = try temporaryDirectory().appendingPathComponent("closed", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        try #require(getuid() != 0, "root ignores permission bits")
        #expect(ReadOnlyDirectoryProbe().probe(dir) == .denied)
    }

    @Test func probeChangesNothing() throws {
        let dir = try temporaryDirectory()
        try Data("x".utf8).write(to: dir.appendingPathComponent("file"))
        let before = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        let modifiedBefore = try FileManager.default.attributesOfItem(atPath: dir.path)[.modificationDate] as? Date
        _ = ReadOnlyDirectoryProbe().probe(dir)
        let after = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        let modifiedAfter = try FileManager.default.attributesOfItem(atPath: dir.path)[.modificationDate] as? Date
        #expect(before == after)
        #expect(modifiedBefore == modifiedAfter)
    }

    @Test func errnoMapping() {
        #expect(ReadOnlyDirectoryProbe.outcome(errno: EPERM) == .denied)
        #expect(ReadOnlyDirectoryProbe.outcome(errno: EACCES) == .denied)
        #expect(ReadOnlyDirectoryProbe.outcome(errno: ENOENT) == .missing)
        #expect(ReadOnlyDirectoryProbe.outcome(errno: EIO) == .failed(EIO))
    }
}

@Suite struct OnboardingFlowTests {
    @Test func stepsRunInDesignOrder() {
        #expect(OnboardingStep.allCases == [.promise, .fullDiskAccess, .firstScan])
        #expect(OnboardingStep.promise.next == .fullDiskAccess)
        #expect(OnboardingStep.fullDiskAccess.next == .firstScan)
        #expect(OnboardingStep.firstScan.next == nil)
        #expect(OnboardingStep.promise.previous == nil)
        #expect(OnboardingStep.firstScan.previous == .fullDiskAccess)
        #expect(OnboardingStep.promise.isFirst)
        #expect(OnboardingStep.firstScan.isLast)
    }

    @Test func showsOnFirstLaunchOnly() {
        #expect(OnboardingLaunch.shouldShow(settings: .defaults, arguments: []))
        #expect(!OnboardingLaunch.shouldShow(settings: AppSettings(onboardingShown: true), arguments: []))
    }

    @Test func forceArgumentShowsItAgain() {
        let settings = AppSettings(onboardingShown: true)
        #expect(OnboardingLaunch.shouldShow(settings: settings, arguments: ["Fluff", "--fake-data", "--show-onboarding"]))
    }

    @Test func sidebarStateIsStoredAndOffInAnOlderFile() throws {
        #expect(!AppSettings.defaults.sidebarCollapsed)
        let data = try JSONEncoder().encode(AppSettings(sidebarCollapsed: true))
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).sidebarCollapsed)
        let older = Data(#"{"onboardingShown": true}"#.utf8)
        #expect(!(try JSONDecoder().decode(AppSettings.self, from: older).sidebarCollapsed))
    }

    @Test func onboardingFlagDefaultsToNotShownAndRoundTrips() throws {
        #expect(!AppSettings.defaults.onboardingShown)
        let data = try JSONEncoder().encode(AppSettings(onboardingShown: true))
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).onboardingShown)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{ "launchAtLogin": true }"#.utf8))
        #expect(!old.onboardingShown)
    }
}

@Suite struct SkippedAreaSummaryTests {
    private let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)

    private func denied(_ path: String) -> SkippedPath {
        SkippedPath(url: URL(fileURLWithPath: path), reason: .permissionDenied)
    }

    @Test func groupsByFirstFolderUnderLibrary() {
        let areas = SkippedArea.summarize([
            denied("/Users/example/Library/Mail/V10/INBOX"),
            denied("/Users/example/Library/Mail/V10/Sent"),
            denied("/Users/example/Library/Safari"),
            denied("/Users/example/Library/Containers/com.example.app/Data"),
        ], home: home)
        #expect(areas == [
            SkippedArea(displayPath: "~/Library/Mail", count: 2),
            SkippedArea(displayPath: "~/Library/Containers", count: 1),
            SkippedArea(displayPath: "~/Library/Safari", count: 1),
        ])
    }

    @Test func groupsOtherHomeFoldersByTopLevel() {
        let areas = SkippedArea.summarize([denied("/Users/example/Pictures/Photos Library.photoslibrary/db")], home: home)
        #expect(areas == [SkippedArea(displayPath: "~/Pictures", count: 1)])
    }

    @Test func keepsPathsOutsideHome() {
        let areas = SkippedArea.summarize([denied("/Library/Application Support/com.apple.TCC")], home: home)
        #expect(areas == [SkippedArea(displayPath: "/Library/Application Support/com.apple.TCC", count: 1)])
    }

    @Test func ignoresOtherSkipReasons() {
        let areas = SkippedArea.summarize([
            SkippedPath(url: URL(fileURLWithPath: "/Users/example/Volumes"), reason: .mountPoint),
            SkippedPath(url: URL(fileURLWithPath: "/Users/example/broken"), reason: .readError),
        ], home: home)
        #expect(areas.isEmpty)
    }

    @Test func similarPrefixIsNotHome() {
        let areas = SkippedArea.summarize([denied("/Users/example2/Library/Mail")], home: home)
        #expect(areas == [SkippedArea(displayPath: "/Users/example2/Library/Mail", count: 1)])
    }
}
