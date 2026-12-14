import Foundation

/// Sizes paths the scan tree does not contain, for example after a quick scan or for pruned directories.
/// Implementations only read metadata and never change anything.
public protocol PathSizing: Sendable {
    /// The item at `url` with its allocated size, or nil when nothing readable is there.
    /// Symbolic links are never followed, so a link returns nil.
    func item(at url: URL) async -> Item?
    /// Names of the entries directly inside `directory`, used to expand globs. Empty when unreadable.
    func childNames(of directory: URL) async -> [String]
}

/// Reads sizes from disk with `lstat`. Counts allocated bytes, counts hard links once,
/// does not cross into other volumes and does not follow symbolic links.
public struct FileSystemPathSizer: PathSizing {
    public init() {}

    public func item(at url: URL) async -> Item? {
        Self.measure(url)
    }

    public func childNames(of directory: URL) async -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    static func measure(_ url: URL) -> Item? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        guard type != S_IFLNK else { return nil }
        let modified = Date(
            timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9
        )
        var bytes = Int64(info.st_blocks) * 512
        if type == S_IFDIR {
            bytes += directoryContentBytes(url, device: info.st_dev)
        }
        return Item(url: url, bytes: bytes, inode: UInt64(info.st_ino), modified: modified)
    }

    private static func directoryContentBytes(_ root: URL, device: dev_t) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil, options: [], errorHandler: { _, _ in true })
        else { return 0 }
        var total: Int64 = 0
        var seenLinks = Set<UInt64>()
        while let next = enumerator.nextObject() as? URL {
            var info = stat()
            guard lstat(next.path, &info) == 0 else { continue }
            if info.st_dev != device {
                enumerator.skipDescendants()
                continue
            }
            let type = info.st_mode & S_IFMT
            if type != S_IFDIR, info.st_nlink > 1 {
                guard seenLinks.insert(UInt64(info.st_ino)).inserted else { continue }
            }
            total += Int64(info.st_blocks) * 512
        }
        return total
    }
}
