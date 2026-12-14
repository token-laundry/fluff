import Foundation

enum ExecutorRemovalError: Error, Equatable {
    /// What is at the path now is not the item the guard verified.
    case identityChanged
    /// A directory inside the target is on another volume. Mount points are not crossed.
    case crossesVolume(String)
    case system(operation: String, name: String, code: Int32)

    var message: String {
        switch self {
        case .identityChanged: "the item changed while it was being removed"
        case .crossesVolume(let name): "\(name) is on another volume"
        case .system(let operation, let name, let code): "\(operation) failed for \(name), errno \(code)"
        }
    }
}

/// Permanent removal. The only place in the app that unlinks anything.
///
/// Everything is addressed through directory file descriptors, never by a path that could be
/// re-pointed after the guard looked at it. The target is identified by inode from its parent
/// directory, opened without following symlinks and checked again by descriptor. Below it,
/// every entry is unlinked relative to the descriptor of the directory that holds it, so a
/// symlink inside the target is removed as a link and never followed.
enum ExecutorRemoval {
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    /// Removes the item at `resolvedPath`, which must be the path the guard returned.
    /// Refuses when the inode there is not `expectedInode`.
    static func remove(resolvedPath: String, expectedInode: UInt64) throws(ExecutorRemovalError) {
        let parentPath = (resolvedPath as NSString).deletingLastPathComponent
        let name = (resolvedPath as NSString).lastPathComponent
        guard resolvedPath.hasPrefix("/"), !name.isEmpty, name != ".", name != "..", name != "/" else {
            throw ExecutorRemovalError.identityChanged
        }
        let parent = open(parentPath, directoryFlags)
        guard parent >= 0 else {
            throw ExecutorRemovalError.system(operation: "open", name: "parent directory", code: errno)
        }
        defer { close(parent) }

        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0, UInt64(info.st_ino) == expectedInode else {
            throw ExecutorRemovalError.identityChanged
        }
        guard info.st_mode & S_IFMT == S_IFDIR else {
            try unlink(name, in: parent, directory: false)
            return
        }
        let descriptor = try openDirectory(name, in: parent, expecting: info)
        try removeContents(of: descriptor, device: info.st_dev)
        try unlink(name, in: parent, directory: true)
    }

    /// Opens a child directory without following a symlink and checks it is still the
    /// object that was just examined.
    private static func openDirectory(_ name: String, in parent: Int32, expecting expected: stat) throws(ExecutorRemovalError) -> Int32 {
        let descriptor = openat(parent, name, directoryFlags)
        guard descriptor >= 0 else {
            throw ExecutorRemovalError.system(operation: "open", name: name, code: errno)
        }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, opened.st_ino == expected.st_ino, opened.st_dev == expected.st_dev else {
            close(descriptor)
            throw ExecutorRemovalError.identityChanged
        }
        return descriptor
    }

    /// Empties the directory behind `descriptor` and closes it.
    private static func removeContents(of descriptor: Int32, device: dev_t) throws(ExecutorRemovalError) {
        guard let stream = fdopendir(descriptor) else {
            let code = errno
            close(descriptor)
            throw ExecutorRemovalError.system(operation: "read", name: "directory", code: code)
        }
        defer { closedir(stream) }

        // Names are collected first, so the directory is not changed while it is being read.
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                    String(cString: $0)
                }
            }
            if name != ".", name != ".." {
                names.append(name)
            }
        }

        for name in names {
            var info = stat()
            guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw ExecutorRemovalError.system(operation: "stat", name: name, code: errno)
            }
            let isDirectory = info.st_mode & S_IFMT == S_IFDIR
            if isDirectory {
                guard info.st_dev == device else {
                    throw ExecutorRemovalError.crossesVolume(name)
                }
                let child = try openDirectory(name, in: descriptor, expecting: info)
                try removeContents(of: child, device: device)
            }
            try unlink(name, in: descriptor, directory: isDirectory)
        }
    }

    /// Unlinks one entry of the directory behind `parent`. When the directory does not allow
    /// writing, as in read-only package caches, the owner's access is added once and the
    /// unlink retried. The mode is changed through the descriptor, on a directory that is
    /// being removed or that holds the target.
    private static func unlink(_ name: String, in parent: Int32, directory: Bool) throws(ExecutorRemovalError) {
        let flags = directory ? AT_REMOVEDIR : 0
        if unlinkat(parent, name, flags) == 0 { return }
        var code = errno
        if code == EACCES {
            var info = stat()
            if fstat(parent, &info) == 0, fchmod(parent, (info.st_mode & 0o7777) | 0o700) == 0 {
                if unlinkat(parent, name, flags) == 0 { return }
                code = errno
            }
        }
        throw ExecutorRemovalError.system(operation: "remove", name: name, code: code)
    }
}
