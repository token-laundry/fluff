import Foundation

/// A rule path such as `~/Library/Caches/*.ShipIt`, split into components below the home directory.
///
/// Globs work per component with `fnmatch` rules: `*`, `?` and `[...]`. A leading `.` must be
/// matched literally, so `*` never matches `.ssh` or `.git`.
public struct PathPattern: Sendable, Equatable, CustomStringConvertible {
    /// Components below `~`, never empty.
    public let components: [String]

    /// Parses `text`. Returns nil unless it starts with `~/` and has at least one non-empty component.
    public init?(_ text: String) {
        guard text.hasPrefix("~/") else { return nil }
        let parts = text.dropFirst(2).split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty else { return nil }
        components = parts
    }

    public var description: String { "~/" + components.joined(separator: "/") }

    /// Whether any component is a glob.
    public var hasGlob: Bool { components.contains(where: Self.isGlob) }

    /// The path with `~` replaced by `home`. Globs are left as they are.
    public func expanded(home: URL) -> URL {
        components.reduce(home) { $0.appendingPathComponent($1) }
    }

    /// Whether a single path component contains glob characters.
    public static func isGlob(_ component: String) -> Bool {
        component.contains { $0 == "*" || $0 == "?" || $0 == "[" }
    }

    /// Whether `name` matches the single component `pattern`.
    public static func matches(_ pattern: String, _ name: String) -> Bool {
        fnmatch(pattern, name, FNM_PERIOD) == 0
    }
}

extension URL {
    /// The standardized path without a trailing slash, used to compare locations.
    var comparablePath: String {
        let path = standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Whether `self` is `other` or lies below it.
    func isSameOrInside(_ other: URL) -> Bool {
        let mine = comparablePath
        let theirs = other.comparablePath
        return mine == theirs || mine.hasPrefix(theirs == "/" ? "/" : theirs + "/")
    }
}
