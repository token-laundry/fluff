import Foundation
import Testing

@testable import FluffKit

@Suite struct VersionCheckTests {
    @Test func versionsCompareNumberByNumber() throws {
        let a = try #require(AppVersion("0.4.1"))
        let b = try #require(AppVersion("v0.10.0"))
        #expect(a < b)
        #expect(try #require(AppVersion("1.0")) == (try #require(AppVersion("1.0.0"))))
        #expect(try #require(AppVersion("1.0.1")) > (try #require(AppVersion("1.0"))))
        #expect(b.description == "0.10.0")
    }

    @Test(arguments: ["", "v", "1..2", "1.0.0-beta", "1.0.0 ", "latest", "1.2.3.4.5", "1.x", "../../x", "1234567.0", "１.２"])
    func anythingButPlainNumbersIsNoVersion(text: String) {
        #expect(AppVersion(text) == nil)
    }

    @Test func aReplyNamesTheReleasedVersion() {
        let files = #""assets":[{"name":"SHA256SUMS"},{"name":"Fluff-0.5.0.dmg"}]"#
        #expect(VersionCheck.version(inReply: Data("{\"tag_name\":\"v0.5.0\",\"draft\":false,\"prerelease\":false,\(files)}".utf8))?.description == "0.5.0")
        #expect(VersionCheck.version(inReply: Data("{\"tag_name\":\"v0.5.0\",\"prerelease\":true,\(files)}".utf8)) == nil)
        #expect(VersionCheck.version(inReply: Data("{\"tag_name\":\"v0.5.0\",\"draft\":true,\(files)}".utf8)) == nil)
        // The page is up but the build has not put the files on it yet.
        #expect(VersionCheck.version(inReply: Data(#"{"tag_name":"v0.5.0","assets":[]}"#.utf8)) == nil)
        #expect(VersionCheck.version(inReply: Data(#"{"tag_name":"v0.5.0"}"#.utf8)) == nil)
        #expect(VersionCheck.version(inReply: Data(#"{"message":"Not Found"}"#.utf8)) == nil)
        #expect(VersionCheck.version(inReply: Data("<html>".utf8)) == nil)
    }

    @Test func onlyANewerVersionIsAnUpdate() {
        #expect(VersionCheck.update(latest: "0.5.0", current: "0.4.1")?.version.description == "0.5.0")
        #expect(VersionCheck.update(latest: "0.4.1", current: "0.4.1") == nil)
        #expect(VersionCheck.update(latest: "0.4.0", current: "0.4.1") == nil)
        #expect(VersionCheck.update(latest: nil, current: "0.4.1") == nil)
        #expect(VersionCheck.update(latest: "garbage", current: "0.4.1") == nil)
    }

    @Test func theReleasePageIsBuiltHereAndStaysOnTheRepository() throws {
        let update = try #require(VersionCheck.update(latest: "v0.5.0", current: "0.4.1"))
        #expect(update.page.absoluteString == "https://github.com/token-laundry/fluff/releases/tag/v0.5.0")
        #expect(VersionCheck.latestRelease.absoluteString == "https://api.github.com/repos/token-laundry/fluff/releases/latest")
    }

    @Test func aCheckIsDueOnceADayAndSoonerAfterAFailure() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(VersionCheck.isDue(lastCheck: nil, now: now))
        #expect(!VersionCheck.isDue(lastCheck: now.addingTimeInterval(-3 * 3600), now: now))
        #expect(VersionCheck.isDue(lastCheck: now.addingTimeInterval(-25 * 3600), now: now))
        #expect(VersionCheck.isDue(lastCheck: now.addingTimeInterval(-3 * 3600), lastFailed: true, now: now))
        #expect(!VersionCheck.isDue(lastCheck: now.addingTimeInterval(-600), lastFailed: true, now: now))
        #expect(VersionCheck.isDue(lastCheck: now.addingTimeInterval(600), now: now))
    }

    @Test func theCheckerAsksOnlyTheReleaseAddress() async throws {
        let asked = Asked()
        let checker = VersionChecker { url in
            await asked.add(url)
            return Data(#"{"tag_name":"v1.2.3","assets":[{"name":"Fluff-1.2.3.dmg"}]}"#.utf8)
        }
        #expect(try await checker.latestVersion().description == "1.2.3")
        #expect(await asked.urls == [VersionCheck.latestRelease])
    }

    @Test func aFailedRequestAndAnUnreadableReplyBothThrow() async {
        struct Offline: Error {}
        await #expect(throws: Offline.self) { try await VersionChecker { _ in throw Offline() }.latestVersion() }
        await #expect(throws: VersionCheckError.unreadableReply) {
            try await VersionChecker { _ in Data("{}".utf8) }.latestVersion()
        }
    }

    @Test func theStateFileKeepsTheCheckAndLoadsOlderFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fluff-version-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = BackgroundScanStateStore(fileURL: dir.appendingPathComponent("background.json"))
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        try store.save(BackgroundScanState(lastVersionCheck: when, versionCheckFailed: true, latestVersion: "0.5.0"))
        let loaded = store.load()
        #expect(loaded.lastVersionCheck == when)
        #expect(loaded.versionCheckFailed)
        #expect(loaded.latestVersion == "0.5.0")

        try Data(#"{"notifications":{}}"#.utf8).write(to: store.fileURL)
        let older = store.load()
        #expect(older.lastVersionCheck == nil)
        #expect(!older.versionCheckFailed)
        #expect(older.latestVersion == nil)
    }
}

private actor Asked {
    var urls: [URL] = []
    func add(_ url: URL) { urls.append(url) }
}
