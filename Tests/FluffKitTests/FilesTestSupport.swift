import Foundation
import Testing

@testable import FluffKit

/// Builds scan trees by hand, so the tests of the file lists read no disk.
enum FileTree {
    static let home = URL(fileURLWithPath: "/Users/sample", isDirectory: true)
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let megabyte: Int64 = 1_000_000

    static func file(_ url: URL, _ bytes: Int64, ageDays: Int? = 10, inode: UInt64 = 1) -> SizeNode {
        SizeNode(
            url: url, isDirectory: false, bytes: bytes, inode: inode,
            modified: ageDays.map { now.addingTimeInterval(-Double($0) * 86_400 - 60) }, children: [])
    }

    /// A tree below `home` from relative paths. Directories get the sum of what they hold.
    static func tree(home: URL = FileTree.home, _ files: [(path: String, bytes: Int64, ageDays: Int?)], inode: (URL) -> UInt64 = { _ in 1 }) -> SizeTree {
        func node(_ url: URL, _ entries: [(parts: [String], bytes: Int64, ageDays: Int?)]) -> SizeNode {
            var children: [SizeNode] = []
            var order: [String] = []
            var groups: [String: [(parts: [String], bytes: Int64, ageDays: Int?)]] = [:]
            for entry in entries {
                if groups[entry.parts[0]] == nil { order.append(entry.parts[0]) }
                groups[entry.parts[0], default: []].append(entry)
            }
            for name in order {
                let group = groups[name]!
                let child = url.appendingPathComponent(name)
                if group.count == 1, group[0].parts.count == 1 {
                    children.append(file(child, group[0].bytes, ageDays: group[0].ageDays, inode: inode(child)))
                } else {
                    children.append(node(child, group.map { (Array($0.parts.dropFirst()), $0.bytes, $0.ageDays) }))
                }
            }
            children.sort { $0.bytes > $1.bytes }
            return SizeNode(
                url: url, isDirectory: true, bytes: children.reduce(0) { $0 + $1.bytes }, inode: 2, modified: nil, children: children)
        }
        let root = node(home, files.map { ($0.path.split(separator: "/").map(String.init), $0.bytes, $0.ageDays) })
        return SizeTree(root: root, skipped: [], scannedAt: now)
    }
}

/// Real files in a temporary directory that is removed with the fixture.
final class DuplicateFiles {
    let home: FakeHome

    init() throws {
        home = try FakeHome()
    }

    var homeURL: URL { URL(fileURLWithPath: home.home) }

    /// `count` bytes, all `fill`, with single bytes replaced at the given offsets.
    static func content(_ count: Int, fill: UInt8 = 7, changes: [Int: UInt8] = [:]) -> Data {
        var data = Data(repeating: fill, count: count)
        for (offset, byte) in changes { data[offset] = byte }
        return data
    }

    @discardableResult func write(_ relative: String, _ data: Data) throws -> URL {
        let path = home.h(relative)
        try home.dir((path as NSString).deletingLastPathComponent)
        let url = URL(fileURLWithPath: path)
        try data.write(to: url)
        return url
    }

    @discardableResult func hardLink(_ relative: String, to url: URL) throws -> URL {
        let path = home.h(relative)
        try home.dir((path as NSString).deletingLastPathComponent)
        try FileManager.default.linkItem(atPath: url.path, toPath: path)
        return URL(fileURLWithPath: path)
    }

    func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
}

/// Wraps the real reader: counts reads, fails for chosen files, or cancels the running task.
final class ProbeReader: DuplicateFileReading, @unchecked Sendable {
    struct Read: Equatable {
        let name: String
        let offset: Int64
        let whole: Bool
    }

    private let lock = NSLock()
    private let real = PosixDuplicateFileReader()
    private var recorded: [Read] = []
    private let failInfo: Set<String>
    private let failRead: Set<String>
    private let cancelOnRead: Bool

    init(failInfo: Set<String> = [], failRead: Set<String> = [], cancelOnRead: Bool = false) {
        self.failInfo = failInfo
        self.failRead = failRead
        self.cancelOnRead = cancelOnRead
    }

    var reads: [Read] { lock.withLock { recorded } }

    func info(of url: URL) throws -> DuplicateFileInfo {
        if failInfo.contains(url.lastPathComponent) { throw DuplicateReadError(code: EACCES) }
        return try real.info(of: url)
    }

    func read(_ url: URL, offset: Int64, length: Int64?, bufferSize: Int, body: (UnsafeRawBufferPointer) throws -> Void) throws {
        lock.withLock { recorded.append(Read(name: url.lastPathComponent, offset: offset, whole: length == nil)) }
        if failRead.contains(url.lastPathComponent) { throw DuplicateReadError(code: EIO) }
        if cancelOnRead { withUnsafeCurrentTask { $0?.cancel() } }
        try real.read(url, offset: offset, length: length, bufferSize: bufferSize, body: body)
    }
}

/// Collects progress reports.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [DuplicateProgress] = []
    var all: [DuplicateProgress] { lock.withLock { recorded } }
    func add(_ progress: DuplicateProgress) { lock.withLock { recorded.append(progress) } }
}
