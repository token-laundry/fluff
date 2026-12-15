import Foundation

/// What identifies one state of a file: the duplicate finder records it when it hashes, and
/// removal compares it with the disk right before it acts.
public struct FileStamp: Sendable, Hashable {
    public let inode: UInt64
    /// Logical size in bytes, the length of the content.
    public let size: Int64
    /// Modification time, to the precision the file system keeps.
    public let modified: Date

    public init(inode: UInt64, size: Int64, modified: Date) {
        self.inode = inode
        self.size = size
        self.modified = modified
    }
}

/// What `lstat` says about a path.
public struct DuplicateFileInfo: Sendable, Equatable {
    public let stamp: FileStamp
    public let device: Int32
    /// Bytes the file occupies on disk.
    public let allocatedBytes: Int64
    /// False for directories, symlinks, sockets and devices.
    public let isRegularFile: Bool
    /// A cloud placeholder. Reading it would download the content, so it is never read.
    public let isDataless: Bool

    public init(stamp: FileStamp, device: Int32, allocatedBytes: Int64, isRegularFile: Bool, isDataless: Bool) {
        self.stamp = stamp
        self.device = device
        self.allocatedBytes = allocatedBytes
        self.isRegularFile = isRegularFile
        self.isDataless = isDataless
    }
}

/// The file access of the duplicate finder. It only reads. Tests inject failures here.
public protocol DuplicateFileReading: Sendable {
    /// Metadata of `url` without following a symlink.
    func info(of url: URL) throws -> DuplicateFileInfo

    /// Reads `length` bytes from `offset`, or to the end of the file when `length` is nil,
    /// and hands them to `body` in pieces of at most `bufferSize` bytes. The file is never
    /// held in memory as a whole. An error thrown by `body` ends the read and is rethrown.
    func read(
        _ url: URL, offset: Int64, length: Int64?, bufferSize: Int, body: (UnsafeRawBufferPointer) throws -> Void
    ) throws
}

/// A file could not be read.
public struct DuplicateReadError: Error, Sendable, Equatable {
    public let code: Int32

    public init(code: Int32) {
        self.code = code
    }
}

/// The real disk, through `lstat`, `open` and `pread`.
public struct PosixDuplicateFileReader: DuplicateFileReading {
    public init() {}

    public func info(of url: URL) throws -> DuplicateFileInfo {
        var info = stat()
        guard lstat(url.path(percentEncoded: false), &info) == 0 else { throw DuplicateReadError(code: errno) }
        let modified = Date(
            timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        return DuplicateFileInfo(
            stamp: FileStamp(inode: UInt64(info.st_ino), size: Int64(info.st_size), modified: modified),
            device: info.st_dev,
            allocatedBytes: Int64(info.st_blocks) * 512,
            isRegularFile: info.st_mode & S_IFMT == S_IFREG,
            isDataless: info.st_flags & UInt32(SF_DATALESS) != 0
        )
    }

    public func read(
        _ url: URL, offset: Int64, length: Int64?, bufferSize: Int, body: (UnsafeRawBufferPointer) throws -> Void
    ) throws {
        // A symlink is never followed, and a file that would block (a pipe put in place of
        // the file after the scan) is not waited for.
        let descriptor = open(url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw DuplicateReadError(code: errno) }
        defer { close(descriptor) }
        if length == nil {
            // A whole file read once is not worth a place in the system's file cache.
            _ = fcntl(descriptor, F_NOCACHE, 1)
        }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: max(1, bufferSize), alignment: 16)
        defer { buffer.deallocate() }
        var position = offset
        var remaining = length ?? Int64.max
        while remaining > 0 {
            let wanted = Int(min(Int64(buffer.count), remaining))
            let count = pread(descriptor, buffer.baseAddress, wanted, position)
            if count < 0 {
                if errno == EINTR { continue }
                throw DuplicateReadError(code: errno)
            }
            if count == 0 { break }
            try body(UnsafeRawBufferPointer(rebasing: buffer[..<count]))
            position += Int64(count)
            remaining -= Int64(count)
        }
    }
}
