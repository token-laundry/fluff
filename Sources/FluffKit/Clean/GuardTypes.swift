import Foundation

/// What kind of file system object a path names. Symlinks are never followed to decide this.
public enum FileKind: String, Sendable, Codable, CaseIterable {
    case file
    case directory
    case symlink
    /// Sockets, pipes and devices. The guard never allows these.
    case other
}

/// A path the delete engine wants to remove, with what the scan recorded about it.
public struct GuardTarget: Sendable, Equatable {
    /// Absolute path as the scan reported it.
    public let path: String
    /// Inode at scan time. Without it the guard refuses, because identity cannot be verified.
    public let inode: UInt64?
    /// Kind at scan time. Checked when present.
    public let kind: FileKind?

    public init(path: String, inode: UInt64?, kind: FileKind? = nil) {
        self.path = path
        self.inode = inode
        self.kind = kind
    }
}

/// The guard's answer for one target.
public enum GuardDecision: Sendable, Equatable {
    /// The target passed every check. `resolvedPath` is the real location with every
    /// intermediate symlink resolved, and is the only path the executor may act on.
    /// It is `nil` for command targets.
    case allowed(resolvedPath: String?)
    /// The target must not be touched. `detail` is for logs and never for matching.
    case refused(RefusalReason, detail: String)
}

/// Locations no rule can ever remove. Entries are relative to the home directory.
public struct GuardDenylist: Sendable, Equatable {
    /// Directories that are protected together with everything inside them.
    /// A target that contains one of them is refused as well.
    public var subtrees: [String]
    /// Directories that may not be removed themselves. Their contents may be.
    public var exact: [String]
    /// Names that are protected wherever they appear in a path.
    public var componentNames: [String]

    public init(subtrees: [String], exact: [String], componentNames: [String]) {
        self.subtrees = subtrees
        self.exact = exact
        self.componentNames = componentNames
    }

    /// The user's own data: no rule may cover these, and rule validation refuses a pattern
    /// that could reach one. This is the single list both the guard and validation read.
    public static let userData: [String] = [
        ".ssh",
        ".gnupg",
        "Documents",
        "Desktop",
        "Pictures",
        "Library/Keychains",
        "Library/Mail",
        "Library/Messages",
        "Library/Containers/com.apple.mail",
        "Library/Containers/com.apple.MobileSMS",
        "Library/CloudStorage",
        "Library/Mobile Documents",
        "Dropbox",
        "Google Drive",
        "OneDrive",
        "iCloud Drive",
    ]

    /// What Fluff keeps for itself: the action log that History and Put Back read, and
    /// the ignore list, settings and history. A rule may glob the folder around them, so
    /// the matcher leaves them out and the guard refuses them.
    public static let ownData: [String] = [
        "Library/Logs/Fluff",
        "Library/Application Support/Fluff",
    ] + LegacyData.folders

    /// The denylist from the safety model in docs/design.md.
    public static let standard = GuardDenylist(
        subtrees: userData + ownData,
        exact: [
            "Library",
            "Library/Caches",
            "Library/Application Support",
            "Library/Containers",
            "Library/Group Containers",
            "Library/Preferences",
            "Library/Logs",
            "Applications",
            "Downloads",
            "Movies",
            "Music",
            "Public",
        ],
        componentNames: [".git", "Mobile Documents"]
    )
}

/// An application that is running right now, as far as the guard needs to know it.
public struct RunningApp: Sendable, Equatable {
    public let bundleID: String?
    public let name: String?

    public init(bundleID: String?, name: String?) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// Lists running applications. When it throws, the guard refuses app data.
public typealias RunningAppsProvider = @Sendable () throws -> [RunningApp]

/// Why the guard refused, carried internally until it becomes a `GuardDecision`.
struct GuardRefusal: Error, Equatable {
    let reason: RefusalReason
    let detail: String

    init(_ reason: RefusalReason, _ detail: String) {
        self.reason = reason
        self.detail = detail
    }
}
