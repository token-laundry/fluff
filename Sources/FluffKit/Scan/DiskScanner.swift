import Darwin
import Foundation

/// The scanner. Walks a directory tree in parallel and builds a `SizeTree` of allocated bytes.
///
/// Guarantees:
/// - Only metadata is read. Files are never opened, nothing is written.
/// - Symlinks are never followed. Their own allocation is counted.
/// - Mount points are not crossed. They are reported as skipped with `.mountPoint`.
/// - A file with several hard links is counted once per scan.
/// - Dataless (cloud placeholder) files and directories are sized from metadata and never opened or listed.
/// - Unreadable directories are reported as skipped with the reason.
///
/// The tree keeps files and directories of at least `minNodeBytes`, plus every path in `keepPaths`
/// and its ancestors. Smaller items still count toward their parent's size.
public struct DiskScanner: Scanning {
    public struct Options: Sendable {
        /// Items smaller than this are summed into their parent but not listed as nodes.
        public var minNodeBytes: Int64
        /// Paths that stay in the tree whatever their size, together with their ancestors.
        public var keepPaths: [URL]
        /// Directories read at the same time.
        public var maxConcurrentReads: Int
        /// Minimum time between two progress events.
        public var progressInterval: Duration
        /// Use `getattrlistbulk`. When false, every directory is read with `readdir` and `lstat`.
        public var useBulkAttributes: Bool

        public init(
            minNodeBytes: Int64 = 1_000_000,
            keepPaths: [URL] = [],
            maxConcurrentReads: Int = ProcessInfo.processInfo.activeProcessorCount * 2,
            progressInterval: Duration = .milliseconds(100),
            useBulkAttributes: Bool = true
        ) {
            self.minNodeBytes = minNodeBytes
            self.keepPaths = keepPaths
            self.maxConcurrentReads = max(1, maxConcurrentReads)
            self.progressInterval = progressInterval
            self.useBulkAttributes = useBulkAttributes
        }
    }

    public let options: Options

    public init(options: Options = Options()) {
        self.options = options
    }

    public func scan(_ root: URL, mode: ScanMode) -> AsyncStream<ScanEvent> {
        let options = options
        return AsyncStream(bufferingPolicy: .unbounded) { continuation in
            let task = Task {
                var walk = ScanWalk(options: options, emit: { _ = continuation.yield($0) })
                if let tree = await walk.run(root: root, mode: mode), !Task.isCancelled {
                    continuation.yield(.finished(tree))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - Path helpers

enum ScanPath {
    /// The path of `url` without a trailing slash and without `.` or `..` components. Symlinks are not resolved.
    static func normalized(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path.count > 1 && path.hasSuffix("/") {
            return String(path.dropLast())
        }
        return path
    }

    static func join(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }

    /// `path` and each of its ancestors.
    static func withAncestors(_ path: String) -> [String] {
        var result = [path]
        var current = path
        while current != "/" && !current.isEmpty {
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current { break }
            result.append(parent)
            current = parent
        }
        return result
    }

    static func isInside(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }
}

// MARK: - Walk

/// A directory found during the walk. Records are numbered in discovery order, so a child always
/// has a higher id than its parent and the tree can be summed in one reverse pass.
private struct DirectoryRecord {
    let path: String
    let inode: UInt64
    let modified: Date?
    var ownBytes: Int64 = 0
    var files: [SizeNode] = []
    var children: [Int] = []
}

/// A directory to read, sent to a worker.
private struct ReadJob: Sendable {
    let id: Int
    let path: String
    let expectedDevice: dev_t?
}

/// What a worker found in one directory. Small files with one link are already summed.
private struct ReadOutcome: Sendable {
    struct LinkedFile: Sendable {
        let name: String
        let bytes: Int64
        let inode: UInt64
        let modified: Date?
    }

    let job: ReadJob
    var failure: SkipReason?
    var device: dev_t = 0
    var entryCount = 0
    var smallBytes: Int64 = 0
    var keptFiles: [SizeNode] = []
    var linkedFiles: [LinkedFile] = []
    var directories: [DirectoryEntry] = []
}

private struct HardLinkKey: Hashable {
    let device: dev_t
    let inode: UInt64
}

private struct ScanWalk {
    let options: Options
    let emit: @Sendable (ScanEvent) -> Void
    typealias Options = DiskScanner.Options

    private var records: [DirectoryRecord] = []
    private var skipped: [SkippedPath] = []
    private var keep: Set<String> = []
    private var seenLinks: Set<HardLinkKey> = []
    private var pending: [ReadJob] = []
    private var entriesSeen = 0
    private var bytesSeen: Int64 = 0
    private var lastProgress = ContinuousClock.now
    private var rootFile: SizeNode?

    init(options: Options, emit: @escaping @Sendable (ScanEvent) -> Void) {
        self.options = options
        self.emit = emit
    }

    mutating func run(root: URL, mode: ScanMode) async -> SizeTree? {
        let rootPath = ScanPath.normalized(root)
        for url in options.keepPaths {
            keep.formUnion(ScanPath.withAncestors(ScanPath.normalized(url)))
        }

        var rootInfo = stat()
        guard lstat(rootPath, &rootInfo) == 0 else {
            let code = errno
            skip(rootPath, reason: Self.reason(errno: code))
            return finish(rootPath: rootPath, rootIsDirectory: true)
        }
        guard rootInfo.st_mode & S_IFMT == S_IFDIR else {
            // A file or symlink as root: size it from its own metadata.
            let bytes = Int64(rootInfo.st_blocks) * 512
            rootFile = SizeNode(
                url: URL(fileURLWithPath: rootPath, isDirectory: false), isDirectory: false, bytes: bytes,
                inode: UInt64(rootInfo.st_ino), modified: BulkDirectoryReader.date(rootInfo.st_mtimespec),
                children: [])
            return finish(rootPath: rootPath, rootIsDirectory: false)
        }
        records.append(
            DirectoryRecord(
                path: rootPath, inode: UInt64(rootInfo.st_ino),
                modified: BulkDirectoryReader.date(rootInfo.st_mtimespec)))

        switch mode {
        case .full:
            pending.append(ReadJob(id: 0, path: rootPath, expectedDevice: nil))
        case .quick(let roots):
            seedQuick(roots: roots, rootPath: rootPath, rootDevice: rootInfo.st_dev)
        }

        await walk()
        if Task.isCancelled {
            return nil
        }
        return finish(rootPath: rootPath, rootIsDirectory: true)
    }

    // MARK: Quick mode

    /// Adds each quick root to the walk. Directories between the scan root and a quick root are
    /// placed in the tree without being listed, so their size is only the sum of the quick roots below them.
    private mutating func seedQuick(roots: [URL], rootPath: String, rootDevice: dev_t) {
        var paths = roots.map(ScanPath.normalized).filter { ScanPath.isInside($0, rootPath) }
        paths.sort()
        var unique: [String] = []
        for path in paths where !unique.contains(where: { ScanPath.isInside(path, $0) }) {
            unique.append(path)
        }
        var idByPath: [String: Int] = [rootPath: 0]
        for path in unique {
            if path == rootPath {
                pending.append(ReadJob(id: 0, path: rootPath, expectedDevice: nil))
                continue
            }
            var info = stat()
            guard lstat(path, &info) == 0 else {
                // Rule paths are often absent. That is not a failure.
                continue
            }
            keep.formUnion(ScanPath.withAncestors(path))
            // Create placeholder records for the directories in between.
            let relative = path.dropFirst(rootPath == "/" ? 1 : rootPath.count + 1)
            var components = relative.split(separator: "/").map(String.init)
            let leaf = components.removeLast()
            var parentID = 0
            var current = rootPath
            var crossedMount = false
            for component in components {
                current = ScanPath.join(current, component)
                if let id = idByPath[current] {
                    parentID = id
                    continue
                }
                var dirInfo = stat()
                guard lstat(current, &dirInfo) == 0, dirInfo.st_mode & S_IFMT == S_IFDIR else {
                    crossedMount = true
                    break
                }
                if dirInfo.st_dev != rootDevice {
                    skip(current, reason: .mountPoint)
                    crossedMount = true
                    break
                }
                let id = addRecord(
                    parent: parentID, path: current, inode: UInt64(dirInfo.st_ino),
                    modified: BulkDirectoryReader.date(dirInfo.st_mtimespec))
                idByPath[current] = id
                parentID = id
            }
            if crossedMount {
                continue
            }
            let modified = BulkDirectoryReader.date(info.st_mtimespec)
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                if info.st_dev != rootDevice {
                    skip(path, reason: .mountPoint)
                    continue
                }
                let id = addRecord(parent: parentID, path: path, inode: UInt64(info.st_ino), modified: modified)
                idByPath[path] = id
                if info.st_flags & UInt32(SF_DATALESS) == 0 {
                    pending.append(ReadJob(id: id, path: path, expectedDevice: rootDevice))
                }
            default:
                var bytes = Int64(info.st_blocks) * 512
                if info.st_nlink > 1 && !seenLinks.insert(HardLinkKey(device: info.st_dev, inode: UInt64(info.st_ino))).inserted {
                    bytes = 0
                }
                records[parentID].ownBytes += bytes
                records[parentID].files.append(
                    SizeNode(
                        url: URL(fileURLWithPath: ScanPath.join(records[parentID].path, leaf), isDirectory: false),
                        isDirectory: false, bytes: bytes, inode: UInt64(info.st_ino), modified: modified,
                        children: []))
                entriesSeen += 1
                bytesSeen += bytes
            }
        }
    }

    // MARK: Parallel walk

    private mutating func walk() async {
        let useBulk = options.useBulkAttributes
        let minBytes = options.minNodeBytes
        let keep = keep
        let limit = options.maxConcurrentReads
        await withTaskGroup(of: ReadOutcome.self) { group in
            var running = 0
            while true {
                while running < limit, let job = pending.popLast() {
                    if Task.isCancelled { break }
                    group.addTask {
                        Self.read(job, useBulk: useBulk, minBytes: minBytes, keep: keep)
                    }
                    running += 1
                }
                guard running > 0, let outcome = await group.next() else {
                    break
                }
                running -= 1
                if Task.isCancelled {
                    pending.removeAll()
                    group.cancelAll()
                    continue
                }
                merge(outcome)
                reportProgress(currentPath: outcome.job.path)
            }
        }
    }

    /// Runs on a worker. Reads one directory and summarises it.
    private static func read(_ job: ReadJob, useBulk: Bool, minBytes: Int64, keep: Set<String>) -> ReadOutcome {
        var outcome = ReadOutcome(job: job)
        if Task.isCancelled {
            return outcome
        }
        switch BulkDirectoryReader.read(path: job.path, expectedDevice: job.expectedDevice, useBulk: useBulk) {
        case .failed(let code):
            outcome.failure = reason(errno: code)
        case .mountPoint:
            outcome.failure = .mountPoint
        case .entries(let entries, let device):
            outcome.device = device
            outcome.entryCount = entries.count
            let checkKeep = !keep.isEmpty
            for entry in entries {
                switch entry.kind {
                case .directory:
                    outcome.directories.append(entry)
                default:
                    if entry.linkCount > 1 {
                        outcome.linkedFiles.append(
                            .init(name: entry.name, bytes: entry.allocatedBytes, inode: entry.inode, modified: entry.modified))
                        continue
                    }
                    let path = (entry.allocatedBytes >= minBytes || checkKeep) ? ScanPath.join(job.path, entry.name) : ""
                    if entry.allocatedBytes >= minBytes || (checkKeep && keep.contains(path)) {
                        outcome.keptFiles.append(
                            SizeNode(
                                url: URL(fileURLWithPath: path, isDirectory: false), isDirectory: false,
                                bytes: entry.allocatedBytes, inode: entry.inode, modified: entry.modified, children: []))
                    }
                    outcome.smallBytes += entry.allocatedBytes
                }
            }
        }
        return outcome
    }

    /// Folds a worker's result into the records. Runs on the walk task only, so no locking is needed.
    private mutating func merge(_ outcome: ReadOutcome) {
        let id = outcome.job.id
        let path = outcome.job.path
        if let failure = outcome.failure {
            skip(path, reason: failure)
            return
        }
        entriesSeen += outcome.entryCount
        var bytes = outcome.smallBytes
        records[id].files.append(contentsOf: outcome.keptFiles)
        for file in outcome.linkedFiles {
            let first = seenLinks.insert(HardLinkKey(device: outcome.device, inode: file.inode)).inserted
            let counted = first ? file.bytes : 0
            bytes += counted
            let filePath = ScanPath.join(path, file.name)
            if counted >= options.minNodeBytes || keep.contains(filePath) {
                records[id].files.append(
                    SizeNode(
                        url: URL(fileURLWithPath: filePath, isDirectory: false), isDirectory: false, bytes: counted,
                        inode: file.inode, modified: file.modified, children: []))
            }
        }
        records[id].ownBytes += bytes
        bytesSeen += bytes

        for entry in outcome.directories {
            let childPath = ScanPath.join(path, entry.name)
            let childID = addRecord(parent: id, path: childPath, inode: entry.inode, modified: entry.modified)
            if entry.isMountPoint {
                skip(childPath, reason: .mountPoint)
                continue
            }
            if entry.isDataless {
                // Listing a dataless directory can make the file provider download it. Keep it as a leaf.
                continue
            }
            // A firmlink leads to another volume of the same volume group, which is allowed.
            let expected: dev_t? = entry.isFirmlink ? nil : outcome.device
            pending.append(ReadJob(id: childID, path: childPath, expectedDevice: expected))
        }
    }

    private mutating func addRecord(parent: Int, path: String, inode: UInt64, modified: Date?) -> Int {
        let id = records.count
        records.append(DirectoryRecord(path: path, inode: inode, modified: modified))
        records[parent].children.append(id)
        return id
    }

    private mutating func skip(_ path: String, reason: SkipReason) {
        let item = SkippedPath(url: URL(fileURLWithPath: path, isDirectory: true), reason: reason)
        skipped.append(item)
        emit(.skipped(item))
    }

    private mutating func reportProgress(currentPath: String) {
        let now = ContinuousClock.now
        guard now - lastProgress >= options.progressInterval else { return }
        lastProgress = now
        emit(.progress(ScanProgress(entriesSeen: entriesSeen, bytesSeen: bytesSeen, currentPath: currentPath)))
    }

    static func reason(errno code: Int32) -> SkipReason {
        code == EACCES || code == EPERM ? .permissionDenied : .readError
    }

    // MARK: Tree

    private mutating func finish(rootPath: String, rootIsDirectory: Bool) -> SizeTree {
        emit(.progress(ScanProgress(entriesSeen: entriesSeen, bytesSeen: bytesSeen, currentPath: rootPath)))
        let root: SizeNode
        if let rootFile {
            root = rootFile
        } else if records.isEmpty {
            root = SizeNode(
                url: URL(fileURLWithPath: rootPath, isDirectory: rootIsDirectory), isDirectory: rootIsDirectory,
                bytes: 0, inode: 0, modified: nil, children: [])
        } else {
            root = buildTree()
        }
        return SizeTree(root: root, skipped: skipped, scannedAt: Date())
    }

    /// Sums sizes bottom-up and builds nodes for the directories that stay in the tree.
    /// A directory that stays always has a parent that stays: sizes only grow upward and
    /// `keep` holds the ancestors of every kept path.
    private mutating func buildTree() -> SizeNode {
        var totals = [Int64](repeating: 0, count: records.count)
        var nodes: [Int: SizeNode] = [:]
        for id in stride(from: records.count - 1, through: 0, by: -1) {
            let record = records[id]
            var total = record.ownBytes
            var children = record.files
            for child in record.children {
                total += totals[child]
                if let node = nodes.removeValue(forKey: child) {
                    children.append(node)
                }
            }
            totals[id] = total
            guard id == 0 || total >= options.minNodeBytes || keep.contains(record.path) else {
                continue
            }
            children.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.url.path < $1.url.path }
            nodes[id] = SizeNode(
                url: URL(fileURLWithPath: record.path, isDirectory: true), isDirectory: true, bytes: total,
                inode: record.inode, modified: record.modified, children: children)
            records[id].files = []
        }
        return nodes[0]!
    }
}
