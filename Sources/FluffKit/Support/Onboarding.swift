import Foundation

/// The three onboarding steps from section 10 of docs/design.md, in order.
public enum OnboardingStep: Int, CaseIterable, Sendable, Identifiable {
    /// What the app does and does not do.
    case promise
    /// Full Disk Access, optional.
    case fullDiskAccess
    /// The first scan.
    case firstScan

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .promise: "What Fluff does"
        case .fullDiskAccess: "Full Disk Access"
        case .firstScan: "First scan"
        }
    }

    /// The step after this one, nil on the last step.
    public var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    /// The step before this one, nil on the first step.
    public var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }
    public var isFirst: Bool { previous == nil }
    public var isLast: Bool { next == nil }
}

/// When onboarding opens on launch.
public enum OnboardingLaunch {
    /// Launch argument that opens onboarding even when it was shown before:
    /// `Fluff.app/Contents/MacOS/Fluff --fake-data --show-onboarding`.
    public static let forceArgument = "--show-onboarding"

    /// Onboarding opens once, until the user finishes or skips it, or when forced.
    public static func shouldShow(settings: AppSettings, arguments: [String]) -> Bool {
        arguments.contains(forceArgument) || !settings.onboardingShown
    }
}

/// A folder the scanner could not read for lack of permission, with how many skipped paths it holds.
public struct SkippedArea: Sendable, Equatable, Identifiable {
    /// The folder, with the home folder written as `~`.
    public let displayPath: String
    /// Skipped paths inside it.
    public let count: Int

    public var id: String { displayPath }

    public init(displayPath: String, count: Int) {
        self.displayPath = displayPath
        self.count = count
    }

    /// Areas macOS keeps closed without Full Disk Access. Shown before a scan, when the
    /// scanner has not reported anything yet.
    public static let protectedWithoutFullDiskAccess: [String] = [
        "Mail",
        "Messages",
        "Safari",
        "Other apps' data in ~/Library/Containers and ~/Library/Group Containers",
        "Some other folders macOS protects",
    ]

    /// Groups the paths skipped with `permissionDenied` into folders a person recognizes:
    /// the first folder under `~/Library`, the first folder under `~` otherwise, the full path
    /// outside the home folder. Largest count first, then by path.
    public static func summarize(_ skipped: [SkippedPath], home: URL) -> [SkippedArea] {
        let homeComponents = home.standardizedFileURL.pathComponents
        var counts: [String: Int] = [:]
        for item in skipped where item.reason == .permissionDenied {
            counts[area(for: item.url, homeComponents: homeComponents), default: 0] += 1
        }
        return counts
            .map { SkippedArea(displayPath: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.displayPath < $1.displayPath }
    }

    private static func area(for url: URL, homeComponents: [String]) -> String {
        let components = url.standardizedFileURL.pathComponents
        guard components.count > homeComponents.count,
              Array(components.prefix(homeComponents.count)) == homeComponents
        else {
            return url.standardizedFileURL.path
        }
        let relative = components.dropFirst(homeComponents.count)
        let depth = relative.first == "Library" ? 2 : 1
        return (["~"] + relative.prefix(depth)).joined(separator: "/")
    }
}
