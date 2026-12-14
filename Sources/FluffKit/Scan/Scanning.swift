import Foundation

/// How much of the disk a scan covers.
public enum ScanMode: Sendable, Equatable {
    /// Only the given roots. Cheap enough to run daily in the background.
    case quick(roots: [URL])
    /// The whole tree under the scan root. Feeds the explorer and artifact rules.
    case full
}

/// Why the scanner did not descend into a path.
public enum SkipReason: String, Sendable, Codable {
    /// The process may not read the directory, usually missing Full Disk Access.
    case permissionDenied
    /// The path is the root of another mounted volume.
    case mountPoint
    /// Reading failed for another reason.
    case readError
}

/// A path the scanner could not or did not read.
public struct SkippedPath: Sendable, Equatable {
    public let url: URL
    public let reason: SkipReason

    public init(url: URL, reason: SkipReason) {
        self.url = url
        self.reason = reason
    }
}

/// A snapshot of how far a running scan has got.
public struct ScanProgress: Sendable, Equatable {
    /// Files and directories seen so far.
    public let entriesSeen: Int
    /// Allocated bytes counted so far.
    public let bytesSeen: Int64
    /// The directory being read when the snapshot was taken.
    public let currentPath: String

    public init(entriesSeen: Int, bytesSeen: Int64, currentPath: String) {
        self.entriesSeen = entriesSeen
        self.bytesSeen = bytesSeen
        self.currentPath = currentPath
    }
}

/// One file or directory in a scan result.
public struct SizeNode: Sendable, Equatable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    public let isDirectory: Bool
    /// Allocated bytes on disk. For a directory, the sum of everything below it.
    public let bytes: Int64
    /// Inode number, used to confirm identity before an item is removed.
    public let inode: UInt64
    public let modified: Date?
    /// Children sorted by size, largest first. Empty for files and pruned directories.
    public let children: [SizeNode]

    public init(url: URL, isDirectory: Bool, bytes: Int64, inode: UInt64, modified: Date?, children: [SizeNode]) {
        self.url = url
        self.isDirectory = isDirectory
        self.bytes = bytes
        self.inode = inode
        self.modified = modified
        self.children = children
    }
}

/// The result of a finished scan.
public struct SizeTree: Sendable, Equatable {
    public let root: SizeNode
    public let skipped: [SkippedPath]
    public let scannedAt: Date

    public init(root: SizeNode, skipped: [SkippedPath], scannedAt: Date) {
        self.root = root
        self.skipped = skipped
        self.scannedAt = scannedAt
    }
}

/// What a scan reports while it runs.
public enum ScanEvent: Sendable {
    case progress(ScanProgress)
    case skipped(SkippedPath)
    /// The last event of a successful scan.
    case finished(SizeTree)
}

/// Reads sizes from disk. Never reads file contents and never changes anything.
public protocol Scanning: Sendable {
    /// Scans `root`. The stream ends after `.finished`, or without it when the task is cancelled.
    func scan(_ root: URL, mode: ScanMode) -> AsyncStream<ScanEvent>
}
