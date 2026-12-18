import Foundation

/// User preferences, stored as `settings.json`. See the storage decision in docs/design.md.
public struct AppSettings: Sendable, Codable, Equatable {
    /// Notify on a state change to Tight or Critical and on large growth.
    public var notificationsEnabled: Bool
    /// Ask GitHub Releases once a day whether a newer version exists. Off by default: it is
    /// the only network request the app makes, so the person turns it on. See `VersionCheck`.
    public var versionCheckEnabled: Bool
    /// Open Fluff at login.
    public var launchAtLogin: Bool
    /// Onboarding was finished or skipped once, so it does not open on launch again.
    public var onboardingShown: Bool
    /// The sidebar of the main window is collapsed to a rail of icons.
    public var sidebarCollapsed: Bool
    /// Let macOS run `fluff record` in the background while the app is closed, so the history
    /// has a sample for every day. Off by default: it adds a background item to the Mac.
    public var recordWhileClosed: Bool

    public static let defaults = AppSettings()

    public init(
        notificationsEnabled: Bool = true,
        versionCheckEnabled: Bool = false,
        launchAtLogin: Bool = false,
        onboardingShown: Bool = false,
        sidebarCollapsed: Bool = false,
        recordWhileClosed: Bool = false
    ) {
        self.notificationsEnabled = notificationsEnabled
        self.versionCheckEnabled = versionCheckEnabled
        self.launchAtLogin = launchAtLogin
        self.onboardingShown = onboardingShown
        self.sidebarCollapsed = sidebarCollapsed
        self.recordWhileClosed = recordWhileClosed
    }

    private enum CodingKeys: String, CodingKey {
        case notificationsEnabled
        case versionCheckEnabled
        case launchAtLogin
        case onboardingShown
        case sidebarCollapsed
        case recordWhileClosed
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
        sidebarCollapsed = try container.decodeIfPresent(Bool.self, forKey: .sidebarCollapsed) ?? defaults.sidebarCollapsed
        recordWhileClosed = try container.decodeIfPresent(Bool.self, forKey: .recordWhileClosed) ?? defaults.recordWhileClosed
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
