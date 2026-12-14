import Foundation

/// User preferences, stored as `settings.json`. See the storage decision in docs/design.md.
public struct AppSettings: Sendable, Codable, Equatable {
    /// Notify on a state change to Tight or Critical and on large growth.
    public var notificationsEnabled: Bool
    /// Ask GitHub Releases once in a while whether a newer version exists. Off by default.
    /// The check is not built yet and Settings has no switch for it. The key stays so files
    /// written by earlier versions decode, and so the check has its setting when it arrives.
    public var versionCheckEnabled: Bool
    /// Open Fluff at login.
    public var launchAtLogin: Bool
    /// Onboarding was finished or skipped once, so it does not open on launch again.
    public var onboardingShown: Bool

    public static let defaults = AppSettings()

    public init(
        notificationsEnabled: Bool = true,
        versionCheckEnabled: Bool = false,
        launchAtLogin: Bool = false,
        onboardingShown: Bool = false
    ) {
        self.notificationsEnabled = notificationsEnabled
        self.versionCheckEnabled = versionCheckEnabled
        self.launchAtLogin = launchAtLogin
        self.onboardingShown = onboardingShown
    }

    private enum CodingKeys: String, CodingKey {
        case notificationsEnabled
        case versionCheckEnabled
        case launchAtLogin
        case onboardingShown
    }

    /// Missing keys fall back to the defaults, so a file written by an older version still loads.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings.defaults
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)
            ?? defaults.notificationsEnabled
        versionCheckEnabled = try container.decodeIfPresent(Bool.self, forKey: .versionCheckEnabled)
            ?? defaults.versionCheckEnabled
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        onboardingShown = try container.decodeIfPresent(Bool.self, forKey: .onboardingShown) ?? defaults.onboardingShown
    }
}

/// Reads and writes `AppSettings` as JSON at a given location.
public struct SettingsStore: Sendable {
    /// The settings file. Tests pass a file inside a temporary directory.
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `~/Library/Application Support/Fluff/settings.json`.
    public static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("Fluff", isDirectory: true)
            .appendingPathComponent("settings.json", isDirectory: false)
    }

    /// Returns the stored settings, or the defaults when no file exists yet.
    /// Throws when the file exists but cannot be read or decoded.
    public func load() throws -> AppSettings {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .defaults
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(AppSettings.self, from: data)
    }

    /// Writes the settings atomically, creating the parent directory when needed.
    public func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}
