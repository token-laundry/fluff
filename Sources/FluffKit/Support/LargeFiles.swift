import Foundation

/// One large file of the user's own, as the Files list shows it.
public struct LargeFile: Sendable, Equatable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    /// Allocated bytes on disk, as the scan measured them.
    public let bytes: Int64
    /// Inode at scan time. Removal needs it to confirm the file is still the same one.
    public let inode: UInt64
    public let modified: Date?
    public let kind: FileContentKind
    /// Whole days since the last modification. Nil when the scan has no date for the file.
    public let ageDays: Int?

    public init(url: URL, bytes: Int64, inode: UInt64, modified: Date?, kind: FileContentKind, ageDays: Int?) {
        self.url = url
        self.bytes = bytes
        self.inode = inode
        self.modified = modified
        self.kind = kind
        self.ageDays = ageDays
    }

    /// The same file as a manual pick, for `ManualTrash`.
    public var item: Item { Item(url: url, bytes: bytes, inode: inode, modified: modified) }
}

/// What narrows the list. Nil leaves that property out of the decision.
public struct LargeFileFilter: Sendable, Equatable {
    public var minimumBytes: Int64?
    /// A file without a modification date never passes a minimum age above zero.
    public var minimumAgeDays: Int?
    public var kinds: Set<FileContentKind>?

    public init(minimumBytes: Int64? = nil, minimumAgeDays: Int? = nil, kinds: Set<FileContentKind>? = nil) {
        self.minimumBytes = minimumBytes
        self.minimumAgeDays = minimumAgeDays
        self.kinds = kinds
    }
}

public enum LargeFileSort: String, Sendable, CaseIterable {
    /// Largest first.
    case size
    /// Longest untouched first. Files without a date come last.
    case age
    /// By file name, letter case ignored.
    case name
}

/// Large and old files outside the rules. Reads the scan result only and recommends nothing.
public enum LargeFiles {
    /// A file is listed from this many allocated bytes up. User-facing copy formats this
    /// constant and never writes the number.
    public static let minimumBytes: Int64 = 100_000_000

    /// The files of `tree` with at least `minimumBytes`, largest first. See
    /// `FileCandidates.files` for what is left out.
    ///
    /// - Parameters:
    ///   - matched: Paths the rules matched, `findings.matchedURLs`.
    ///   - now: The moment ages are counted from.
    public static func list(
        in tree: SizeTree, matched: [URL], home: URL, now: Date, minimumBytes: Int64 = LargeFiles.minimumBytes
    ) -> [LargeFile] {
        let files = FileCandidates.files(in: tree, matched: matched, home: home, minimumBytes: minimumBytes).map { node in
            LargeFile(
                url: node.url, bytes: node.bytes, inode: node.inode, modified: node.modified,
                kind: FileContentKind(url: node.url), ageDays: node.modified.map { ageDays(since: $0, now: now) })
        }
        return sorted(files, by: .size)
    }

    /// Whole days from `date` to `now`, never negative.
    public static func ageDays(since date: Date, now: Date) -> Int {
        max(0, Int((now.timeIntervalSince(date) / 86_400).rounded(.down)))
    }

    public static func filtered(_ files: [LargeFile], by filter: LargeFileFilter) -> [LargeFile] {
        files.filter { file in
            if let minimum = filter.minimumBytes, file.bytes < minimum { return false }
            if let minimum = filter.minimumAgeDays, minimum > 0, (file.ageDays ?? -1) < minimum { return false }
            if let kinds = filter.kinds, !kinds.contains(file.kind) { return false }
            return true
        }
    }

    /// Ties fall back to the path, so the order is stable.
    public static func sorted(_ files: [LargeFile], by order: LargeFileSort) -> [LargeFile] {
        files.sorted { left, right in
            switch order {
            case .size:
                if left.bytes != right.bytes { return left.bytes > right.bytes }
            case .age:
                let leftAge = left.ageDays ?? -1
                let rightAge = right.ageDays ?? -1
                if leftAge != rightAge { return leftAge > rightAge }
            case .name:
                let result = left.url.lastPathComponent.caseInsensitiveCompare(right.url.lastPathComponent)
                if result != .orderedSame { return result == .orderedAscending }
            }
            return left.url.path < right.url.path
        }
    }
}
