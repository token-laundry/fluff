import Foundation

/// What the user asked never to be suggested again, stored in `ignore.json`.
///
/// ```json
/// { "rules": ["docker.build-cache"], "paths": ["~/Library/Caches/go-build"] }
/// ```
///
/// An ignored path removes every item that is the path, lies inside it, or contains it,
/// so a cleanup can never reach an ignored location.
public struct IgnoreList: Sendable, Codable, Equatable {
    /// Rule ids that produce no findings.
    public var rules: [String]
    /// Locations starting with `~/` that produce no items.
    public var paths: [String]

    public static let empty = IgnoreList(rules: [], paths: [])

    public init(rules: [String], paths: [String]) {
        self.rules = rules
        self.paths = paths
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rules = try container.decodeIfPresent([String].self, forKey: .rules) ?? []
        paths = try container.decodeIfPresent([String].self, forKey: .paths) ?? []
    }

    /// `~/Library/Application Support/Fluff/ignore.json` for `home`.
    public static func defaultLocation(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Fluff/ignore.json")
    }

    /// Loads the list. A missing file is an empty list. A file that exists but cannot be read or
    /// decoded throws, because cleanup must refuse to run when ignores cannot be honored.
    public static func load(from url: URL) throws -> IgnoreList {
        guard FileManager.default.fileExists(atPath: url.path) else { return .empty }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(IgnoreList.self, from: data)
    }

    public func ignores(ruleId: String) -> Bool {
        rules.contains(ruleId)
    }

    /// Whether `url` overlaps an ignored path. Ignored paths that do not start with `~/` are absolute.
    public func ignores(_ url: URL, home: URL) -> Bool {
        paths.contains { entry in
            let ignored: URL
            if entry == "~" {
                ignored = home
            } else if let pattern = PathPattern(entry) {
                ignored = pattern.expanded(home: home)
            } else {
                ignored = URL(fileURLWithPath: entry)
            }
            return url.isSameOrInside(ignored) || ignored.isSameOrInside(url)
        }
    }
}
