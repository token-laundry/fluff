import Foundation

/// Device and inode. Two paths with the same identity name the same object, whatever
/// their spelling: letter case, firmlinks and symlinks do not matter.
struct FileIdentity: Hashable, Sendable {
    let device: Int32
    let inode: UInt64
}

/// One real component of a resolved path.
struct PathEntry: Equatable, Sendable {
    let name: String
    let identity: FileIdentity
    let kind: FileKind
}

/// A path after physical resolution, from the filesystem root down.
struct ResolvedPath: Equatable, Sendable {
    let entries: [PathEntry]
    /// True when a symlink was followed while already below the marker directory.
    let crossedSymlink: Bool

    var path: String { PathResolver.path(of: entries) }
}

enum PathError: Error, Equatable {
    case missing(String)
    case tooManySymlinks
}

/// Read-only path inspection for the guard. Nothing in here changes the file system.
enum PathResolver {
    static let maxSymlinks = 32

    /// Splits a path into components. Empty components and `.` are dropped, `..` is kept.
    static func components(_ path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." }
    }

    static func path(of entries: some Collection<PathEntry>) -> String {
        "/" + entries.map(\.name).joined(separator: "/")
    }

    /// Reads identity and kind of whatever `path` names, without following a final symlink.
    static func probe(_ path: String, name: String) throws -> PathEntry {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw PathError.missing(path) }
        let kind: FileKind
        switch info.st_mode & S_IFMT {
        case S_IFDIR: kind = .directory
        case S_IFREG: kind = .file
        case S_IFLNK: kind = .symlink
        default: kind = .other
        }
        return PathEntry(
            name: name,
            identity: FileIdentity(device: info.st_dev, inode: UInt64(info.st_ino)),
            kind: kind
        )
    }

    /// Resolves an absolute path the way the kernel would: every component is looked up with
    /// `lstat`, intermediate symlinks are followed and `..` steps up from the real parent.
    /// The final component is only followed when `followFinal` is set.
    /// `marker` is the directory below which followed symlinks are reported.
    static func resolve(_ path: String, followFinal: Bool, marker: FileIdentity?) throws -> ResolvedPath {
        var pending = components(path)
        var entries: [PathEntry] = []
        var followed = 0
        var crossed = false
        while !pending.isEmpty {
            let name = pending.removeFirst()
            if name == ".." {
                _ = entries.popLast()
                continue
            }
            let full = entries.isEmpty ? "/" + name : self.path(of: entries) + "/" + name
            let entry = try probe(full, name: name)
            if entry.kind == .symlink && (followFinal || !pending.isEmpty) {
                followed += 1
                guard followed <= maxSymlinks else { throw PathError.tooManySymlinks }
                if entries.contains(where: { $0.identity == marker }) {
                    crossed = true
                }
                let destination = try FileManager.default.destinationOfSymbolicLink(atPath: full)
                if destination.hasPrefix("/") {
                    entries = []
                }
                pending = components(destination) + pending
                continue
            }
            entries.append(entry)
        }
        return ResolvedPath(entries: entries, crossedSymlink: crossed)
    }

    /// Whether anything below `root` is called `name`, ignoring letter case.
    /// Symlinks are not followed. Throws when a directory cannot be read.
    static func containsEntry(named name: String, under root: String) throws -> Bool {
        let wanted = name.lowercased()
        var stack = [root]
        while let directory = stack.popLast() {
            for child in try FileManager.default.contentsOfDirectory(atPath: directory) {
                if child.lowercased() == wanted {
                    return true
                }
                let childPath = directory + "/" + child
                if try probe(childPath, name: child).kind == .directory {
                    stack.append(childPath)
                }
            }
        }
        return false
    }
}
