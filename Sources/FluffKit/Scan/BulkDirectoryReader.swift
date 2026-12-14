import Darwin
import Foundation

/// One entry of a directory listing. Metadata only, nothing is ever read from the file itself.
struct DirectoryEntry: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case directory
        case regular
        case symlink
        case other
    }

    let name: String
    let kind: Kind
    /// Bytes allocated on disk. Zero for directories.
    let allocatedBytes: Int64
    let inode: UInt64
    /// Hard link count of a file. Always 1 for a directory.
    let linkCount: UInt32
    /// BSD flags (`st_flags`), for example `SF_DATALESS` and `SF_FIRMLINK`.
    let flags: UInt32
    let modified: Date?
    /// True when another file system is mounted on this directory.
    let isMountPoint: Bool

    /// A cloud placeholder whose data is not on disk. Opening or listing it can trigger a download.
    var isDataless: Bool { flags & UInt32(SF_DATALESS) != 0 }
    var isFirmlink: Bool { flags & UInt32(SF_FIRMLINK) != 0 }
}

/// The outcome of reading one directory.
enum DirectoryListing: Sendable, Equatable {
    /// The entries, and the device the directory lives on.
    case entries([DirectoryEntry], device: dev_t)
    /// The directory is the root of a different volume than the caller expected.
    case mountPoint
    /// The directory could not be opened or read.
    case failed(errno: Int32)
}

/// Reads directory listings with `getattrlistbulk(2)`, one syscall per batch of entries,
/// and falls back to `readdir(3)` plus `lstat(2)` on file systems that do not support it.
///
/// The directory is opened with `O_NOFOLLOW`, so a symlink is never followed into.
/// Files are never opened.
enum BulkDirectoryReader {
    /// Size of the buffer handed to `getattrlistbulk`.
    static let bufferSize = 256 * 1024

    /// Lists `path`.
    /// - Parameters:
    ///   - expectedDevice: When set, a directory on any other device is reported as `.mountPoint` and not read.
    ///   - useBulk: Set to false to force the `readdir` fallback.
    static func read(path: String, expectedDevice: dev_t?, useBulk: Bool = true) -> DirectoryListing {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            return .failed(errno: errno)
        }
        var st = stat()
        if fstat(fd, &st) != 0 {
            let code = errno
            close(fd)
            return .failed(errno: code)
        }
        if let expectedDevice, st.st_dev != expectedDevice {
            close(fd)
            return .mountPoint
        }
        if useBulk {
            switch readBulk(fd: fd) {
            case .success(let entries):
                close(fd)
                return .entries(deduplicated(entries), device: st.st_dev)
            case .failure(let code, let firstCall):
                // Only fall back when nothing has been read on this descriptor yet:
                // mixing getattrlistbulk and readdir on one descriptor is undefined.
                guard firstCall, code == ENOTSUP || code == EINVAL || code == ENOSYS else {
                    close(fd)
                    return .failed(errno: code)
                }
            }
        }
        // readFallback takes ownership of the descriptor.
        switch readFallback(fd: fd, device: st.st_dev) {
        case .success(let entries):
            return .entries(deduplicated(entries), device: st.st_dev)
        case .failure(let code, _):
            return .failed(errno: code)
        }
    }

    /// Removes repeated entries for the same name and inode.
    ///
    /// `getattrlistbulk` on macOS 15 can return the same entry more than once in one listing.
    /// The key includes the name so two hard links to one file in the same directory both stay listed.
    static func deduplicated(_ entries: [DirectoryEntry]) -> [DirectoryEntry] {
        struct Key: Hashable {
            let inode: UInt64
            let name: String
        }
        var seen = Set<Key>()
        seen.reserveCapacity(entries.count)
        var result: [DirectoryEntry] = []
        result.reserveCapacity(entries.count)
        for entry in entries where seen.insert(Key(inode: entry.inode, name: entry.name)).inserted {
            result.append(entry)
        }
        return result
    }

    // MARK: - getattrlistbulk

    private enum ReadResult {
        case success([DirectoryEntry])
        case failure(Int32, firstCall: Bool)
    }

    private static let commonAttributes: attrgroup_t =
        attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_NAME)
        | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_FLAGS)
        | attrgroup_t(ATTR_CMN_FILEID)
    private static let directoryAttributes: attrgroup_t = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
    private static let fileAttributes: attrgroup_t =
        attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)

    private static func readBulk(fd: Int32) -> ReadResult {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = commonAttributes
        request.dirattr = directoryAttributes
        request.fileattr = fileAttributes

        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }

        var entries: [DirectoryEntry] = []
        var firstCall = true
        while true {
            // No FSOPT_PACK_INVAL_ATTRS: only returned attributes are packed, so parsing
            // follows the returned attribute set of each entry.
            let count = getattrlistbulk(fd, &request, buffer, bufferSize, 0)
            if count < 0 {
                return .failure(errno, firstCall: firstCall)
            }
            if count == 0 {
                return .success(entries)
            }
            firstCall = false
            var entryStart = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = entryStart.loadUnaligned(as: UInt32.self)
                if let entry = parseEntry(entryStart) {
                    entries.append(entry)
                }
                entryStart += Int(length)
            }
        }
    }

    /// Parses one packed entry. Attributes come in the order documented in getattrlist(2):
    /// the returned set first, then the error (getattrlistbulk(2)), then common, directory and file
    /// attributes in bit order. Every attribute here is a multiple of 4 bytes, so there is no padding.
    private static func parseEntry(_ start: UnsafeRawPointer) -> DirectoryEntry? {
        var field = start + MemoryLayout<UInt32>.size
        let returned = field.loadUnaligned(as: attribute_set_t.self)
        field += MemoryLayout<attribute_set_t>.size

        let common = returned.commonattr
        var entryError: UInt32 = 0
        if common & attrgroup_t(ATTR_CMN_ERROR) != 0 {
            entryError = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        var name = ""
        if common & attrgroup_t(ATTR_CMN_NAME) != 0 {
            let reference = field.loadUnaligned(as: attrreference_t.self)
            let namePointer = (field + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
            name = String(cString: namePointer)
            field += MemoryLayout<attrreference_t>.size
        }
        if entryError != 0 || name.isEmpty {
            return nil
        }
        var objectType: UInt32 = 0
        if common & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            objectType = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        var modified: Date?
        if common & attrgroup_t(ATTR_CMN_MODTIME) != 0 {
            let time = field.loadUnaligned(as: timespec.self)
            modified = date(time)
            field += MemoryLayout<timespec>.size
        }
        var flags: UInt32 = 0
        if common & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
            flags = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        var inode: UInt64 = 0
        if common & attrgroup_t(ATTR_CMN_FILEID) != 0 {
            inode = field.loadUnaligned(as: UInt64.self)
            field += 8
        }
        var mountStatus: UInt32 = 0
        if returned.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0 {
            mountStatus = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        var linkCount: UInt32 = 1
        if returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 {
            linkCount = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        var allocated: Int64 = 0
        if returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 {
            allocated = field.loadUnaligned(as: Int64.self)
            field += 8
        }

        let kind = kind(objectType: objectType)
        return DirectoryEntry(
            name: name,
            kind: kind,
            allocatedBytes: kind == .directory ? 0 : allocated,
            inode: inode,
            linkCount: linkCount,
            flags: flags,
            modified: modified,
            isMountPoint: kind == .directory && mountStatus & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0
        )
    }

    /// Maps `fsobj_type_t` (`enum vtype` in sys/vnode.h: VNON, VREG, VDIR, VBLK, VCHR, VLNK, ...).
    private static func kind(objectType: UInt32) -> DirectoryEntry.Kind {
        switch objectType {
        case 1: return .regular
        case 2: return .directory
        case 5: return .symlink
        default: return .other
        }
    }

    // MARK: - readdir fallback

    private static func readFallback(fd: Int32, device: dev_t) -> ReadResult {
        guard let dir = fdopendir(fd) else {
            let code = errno
            close(fd)
            return .failure(code, firstCall: true)
        }
        defer { closedir(dir) }
        let dirFD = dirfd(dir)
        var entries: [DirectoryEntry] = []
        while true {
            errno = 0
            guard let raw = readdir(dir) else {
                if errno != 0 {
                    return .failure(errno, firstCall: false)
                }
                return .success(entries)
            }
            let name = withUnsafeBytes(of: raw.pointee.d_name) { bytes in
                String(cString: bytes.baseAddress!.assumingMemoryBound(to: CChar.self))
            }
            if name == "." || name == ".." {
                continue
            }
            var st = stat()
            if fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                continue
            }
            let kind: DirectoryEntry.Kind
            switch st.st_mode & S_IFMT {
            case S_IFDIR: kind = .directory
            case S_IFREG: kind = .regular
            case S_IFLNK: kind = .symlink
            default: kind = .other
            }
            entries.append(
                DirectoryEntry(
                    name: name,
                    kind: kind,
                    allocatedBytes: kind == .directory ? 0 : Int64(st.st_blocks) * 512,
                    inode: UInt64(st.st_ino),
                    linkCount: kind == .directory ? 1 : UInt32(st.st_nlink),
                    flags: st.st_flags,
                    modified: date(st.st_mtimespec),
                    isMountPoint: kind == .directory && st.st_dev != device
                ))
        }
    }

    static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }
}
