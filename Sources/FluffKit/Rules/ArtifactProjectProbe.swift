import Foundation

/// Reads the few facts about a project that the pruned scan tree does not hold: whether a small
/// marker file exists and when the project's own files last changed.
/// Implementations only read metadata and never change anything.
public protocol ArtifactProjectProbing: Sendable {
    /// Whether something exists at `url`. A symbolic link counts as itself and is not followed.
    func entryExists(at url: URL) -> Bool
    /// The newest modification time among the regular files of `project`. Entries named in
    /// `skipping` are neither counted nor entered. Nil when it cannot be told.
    func newestChange(in project: URL, skipping: Set<String>) -> Date?
}

/// Answers from disk with `lstat` and directory listings.
///
/// The read is bounded: it stays inside the project directory, never enters the artifact
/// directories, does not follow symbolic links, does not cross into other volumes and does not
/// list dataless (cloud placeholder) directories. A project with more entries than `entryLimit`
/// gives no answer, and the matcher then treats it as fresh.
public struct ArtifactFileSystemProbe: ArtifactProjectProbing {
    public static let defaultEntryLimit = 20_000

    public let entryLimit: Int

    public init(entryLimit: Int = ArtifactFileSystemProbe.defaultEntryLimit) {
        self.entryLimit = entryLimit
    }

    public func entryExists(at url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    public func newestChange(in project: URL, skipping: Set<String>) -> Date? {
        var rootInfo = stat()
        guard lstat(project.path, &rootInfo) == 0, rootInfo.st_mode & S_IFMT == S_IFDIR else { return nil }
        var newest: Date?
        var seen = 0
        var stack = [project.path]
        while let directory = stack.popLast() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { continue }
            for name in names where !skipping.contains(name) {
                seen += 1
                guard seen <= entryLimit else { return nil }
                let path = directory + "/" + name
                var info = stat()
                guard lstat(path, &info) == 0 else { continue }
                switch info.st_mode & S_IFMT {
                case S_IFREG:
                    let modified = Date(
                        timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)
                            + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9)
                    newest = max(newest ?? modified, modified)
                case S_IFDIR:
                    if info.st_dev == rootInfo.st_dev, info.st_flags & UInt32(SF_DATALESS) == 0 {
                        stack.append(path)
                    }
                default:
                    continue
                }
            }
        }
        return newest
    }
}
