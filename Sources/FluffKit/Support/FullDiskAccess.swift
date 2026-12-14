import Foundation

/// Whether this process has Full Disk Access, as far as a read probe can tell.
public enum FullDiskAccessStatus: Sendable, Equatable {
    /// At least one location that only Full Disk Access opens could be listed.
    case granted
    /// Every protected location that exists refused to be listed with a permission error.
    case notGranted
    /// No probe gave a clear answer, for example because none of the locations exist.
    case unknown
}

/// What happened when one protected location was probed.
public enum DirectoryProbeOutcome: Sendable, Equatable {
    /// The directory could be opened and its first entry read.
    case readable
    /// Opening or reading failed with `EPERM` or `EACCES`.
    case denied
    /// The directory does not exist.
    case missing
    /// Another error, with its `errno` value.
    case failed(Int32)
}

/// Reads one directory to see whether this process may list it. Implementations must not
/// create, change or delete anything.
public protocol DirectoryProbing: Sendable {
    func probe(_ directory: URL) -> DirectoryProbeOutcome
}

/// Answers whether this process has Full Disk Access.
public protocol FullDiskAccessChecking: Sendable {
    func status() -> FullDiskAccessStatus
}

/// Checks Full Disk Access by trying to list folders that macOS opens only with Full Disk
/// Access and never shows a permission prompt for.
///
/// macOS has no API that reports Full Disk Access. Apple DTS advises against reading the TCC
/// database (its location and format are private, and on newer systems it can be unreadable even
/// with access granted) and suggests a preflight that tries to read the data the app needs. This
/// is that preflight. `stat` works on these folders without access, so the probe lists them.
///
/// Locations that can raise a prompt are left out on purpose: Desktop, Documents, Downloads,
/// removable and network volumes, and other apps' containers, which ask for "data from other
/// apps" since macOS 14.
public struct FullDiskAccessCheck: FullDiskAccessChecking {
    public let locations: [URL]
    public let prober: any DirectoryProbing

    public init(
        locations: [URL] = FullDiskAccessCheck.defaultLocations(),
        prober: any DirectoryProbing = ReadOnlyDirectoryProbe()
    ) {
        self.locations = locations
        self.prober = prober
    }

    /// `~/Library/Safari`, `~/Library/Mail` and `~/Library/Messages`. Safari's folder exists on
    /// every Mac, the others usually do.
    public static func defaultLocations(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return ["Safari", "Mail", "Messages"].map {
            library.appendingPathComponent($0, isDirectory: true)
        }
    }

    public func status() -> FullDiskAccessStatus {
        Self.decide(locations.map { prober.probe($0) })
    }

    /// One readable location proves access. Without one, a permission error proves its absence.
    /// Missing folders and other errors say nothing.
    public static func decide(_ outcomes: [DirectoryProbeOutcome]) -> FullDiskAccessStatus {
        if outcomes.contains(.readable) { return .granted }
        if outcomes.contains(.denied) { return .notGranted }
        return .unknown
    }
}

/// Opens a directory read only with `opendir`, reads at most one entry and closes it.
/// Writes nothing, follows no symlink at the probed path and never reads file contents.
public struct ReadOnlyDirectoryProbe: DirectoryProbing {
    public init() {}

    public func probe(_ directory: URL) -> DirectoryProbeOutcome {
        let path = directory.path
        var info = stat()
        if lstat(path, &info) != 0 {
            return errno == ENOENT ? .missing : Self.outcome(errno: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { return .failed(ENOTDIR) }

        errno = 0
        guard let handle = opendir(path) else { return Self.outcome(errno: errno) }
        defer { closedir(handle) }
        errno = 0
        if readdir(handle) == nil, errno != 0 {
            return Self.outcome(errno: errno)
        }
        return .readable
    }

    static func outcome(errno code: Int32) -> DirectoryProbeOutcome {
        switch code {
        case EPERM, EACCES: .denied
        case ENOENT: .missing
        default: .failed(code)
        }
    }
}

public enum FullDiskAccessSettings {
    /// Opens System Settings at Privacy & Security > Full Disk Access. The `Privacy_AllFiles`
    /// anchor is listed by the Privacy & Security settings extension, which also answers to the
    /// legacy `com.apple.preference.security` identifier, so the same link works from macOS 13 on.
    public static let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )!
}
