import Foundation

/// A version such as `0.4.1`, compared number by number. A leading `v` is allowed.
public struct AppVersion: Sendable, Equatable, Comparable, CustomStringConvertible {
    public let components: [Int]

    /// Nil unless `text` is one to four numbers joined by dots and nothing else, so a
    /// pre-release tag such as `1.0.0-beta` is not a version here.
    public init?(_ text: String) {
        let body = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 6, part.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(part)
            else { return nil }
            numbers.append(number)
        }
        components = numbers
    }

    public var description: String { components.map(String.init).joined(separator: ".") }

    public static func < (left: AppVersion, right: AppVersion) -> Bool {
        let count = max(left.components.count, right.components.count)
        for index in 0..<count {
            let a = index < left.components.count ? left.components[index] : 0
            let b = index < right.components.count ? right.components[index] : 0
            if a != b { return a < b }
        }
        return false
    }

    public static func == (left: AppVersion, right: AppVersion) -> Bool {
        !(left < right) && !(right < left)
    }
}

/// A released version newer than the one running.
public struct AvailableUpdate: Sendable, Equatable {
    public let version: AppVersion

    /// The release page. Built here from the version, never taken from a reply, so a reply
    /// cannot send the person anywhere else.
    public var page: URL {
        URL(string: "https://github.com/\(VersionCheck.repository)/releases/tag/v\(version)")!
    }
}

/// The optional version check: the one network request Fluff makes, and only when the
/// person turned it on. It asks GitHub Releases for the newest version and compares numbers.
/// Nothing is downloaded and nothing is installed.
public enum VersionCheck {
    public static let repository = "token-laundry/fluff"
    /// The only address the check talks to.
    public static let latestRelease = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    /// Seconds between two checks.
    public static let interval: TimeInterval = 24 * 60 * 60
    /// Seconds to wait after a check that failed.
    public static let retryInterval: TimeInterval = 60 * 60

    /// Whether to ask now. A timestamp in the future (the clock was set back) counts as missing.
    public static func isDue(lastCheck: Date?, lastFailed: Bool = false, now: Date) -> Bool {
        guard let lastCheck, lastCheck <= now else { return true }
        return now.timeIntervalSince(lastCheck) >= (lastFailed ? retryInterval : interval)
    }

    /// The version a reply of the latest-release endpoint names. Nil for a draft, a
    /// pre-release, anything that is not a plain version tag, and a release that has no disk
    /// image yet: the release page appears some minutes before the build puts the files on it.
    public static func version(inReply data: Data) -> AppVersion? {
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            reply["draft"] as? Bool != true, reply["prerelease"] as? Bool != true,
            let tag = reply["tag_name"] as? String,
            let assets = reply["assets"] as? [[String: Any]],
            assets.contains(where: { ($0["name"] as? String)?.hasSuffix(".dmg") == true })
        else { return nil }
        return AppVersion(tag)
    }

    /// The update to show for `latest` when `current` is running. Nil when it is not newer.
    public static func update(latest: String?, current: String) -> AvailableUpdate? {
        guard let latest = latest.flatMap(AppVersion.init), let current = AppVersion(current), latest > current
        else { return nil }
        return AvailableUpdate(version: latest)
    }
}

/// Asks for the newest released version. The request itself is injected, so tests use no network.
public struct VersionChecker: Sendable {
    private let fetch: @Sendable (URL) async throws -> Data

    /// - Parameter fetch: returns the body of a successful reply for the given address.
    public init(fetch: @escaping @Sendable (URL) async throws -> Data) {
        self.fetch = fetch
    }

    /// The newest released version. Throws when the request failed or the reply names none.
    public func latestVersion() async throws -> AppVersion {
        let data = try await fetch(VersionCheck.latestRelease)
        guard let version = VersionCheck.version(inReply: data) else { throw VersionCheckError.unreadableReply }
        return version
    }
}

public enum VersionCheckError: Error, Equatable {
    case unreadableReply
}
