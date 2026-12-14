import Foundation
import Testing

@testable import FluffKit

@Suite struct SettingsStoreTests {
    /// A settings file inside a fresh temporary directory. The directory is not created,
    /// so the store has to create it on save.
    private func temporaryStore() -> SettingsStore {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FluffTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("nested", isDirectory: true)
        return SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
    }

    @Test func defaultsAreConservative() {
        let settings = AppSettings.defaults
        #expect(settings.notificationsEnabled)
        #expect(!settings.versionCheckEnabled)
        #expect(!settings.launchAtLogin)
    }

    @Test func missingFileLoadsDefaults() throws {
        let store = temporaryStore()
        #expect(try store.load() == .defaults)
    }

    @Test func saveThenLoadRoundTrips() throws {
        let store = temporaryStore()
        let settings = AppSettings(notificationsEnabled: false, versionCheckEnabled: true, launchAtLogin: true)
        try store.save(settings)
        #expect(FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(try store.load() == settings)
    }

    @Test func saveOverwritesPreviousFile() throws {
        let store = temporaryStore()
        try store.save(AppSettings(notificationsEnabled: false))
        try store.save(AppSettings(versionCheckEnabled: true))
        #expect(try store.load() == AppSettings(versionCheckEnabled: true))
    }

    @Test func missingKeysFallBackToDefaults() throws {
        let store = temporaryStore()
        try FileManager.default.createDirectory(
            at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{ "versionCheckEnabled": true, "somethingNewer": 3 }"#.utf8).write(to: store.fileURL)
        let loaded = try store.load()
        #expect(loaded.versionCheckEnabled)
        #expect(loaded.notificationsEnabled == AppSettings.defaults.notificationsEnabled)
        #expect(loaded.launchAtLogin == AppSettings.defaults.launchAtLogin)
    }

    @Test func corruptFileThrows() throws {
        let store = temporaryStore()
        try FileManager.default.createDirectory(
            at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.fileURL)
        #expect(throws: (any Error).self) { try store.load() }
    }

    @Test func writtenFileUsesStableKeys() throws {
        let store = temporaryStore()
        try store.save(.defaults)
        let text = try String(contentsOf: store.fileURL, encoding: .utf8)
        #expect(text.contains("\"notificationsEnabled\""))
        #expect(text.contains("\"versionCheckEnabled\""))
        #expect(text.contains("\"launchAtLogin\""))
    }

    @Test func defaultLocationIsInApplicationSupport() {
        let url = SettingsStore.defaultFileURL
        #expect(url.lastPathComponent == "settings.json")
        #expect(url.deletingLastPathComponent().lastPathComponent == "Fluff")
        #expect(url.path.contains("Library/Application Support"))
    }
}
