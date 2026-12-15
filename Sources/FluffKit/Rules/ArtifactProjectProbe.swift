import Foundation

/// The names and markers of one artifact rule, for telling artifact directories from a project's
/// own files: a directory with one of the `names` is an artifact where an entry next to it
/// satisfies one of the `markers`.
public struct ArtifactShape: Sendable, Equatable {
    public let names: Set<String>
    public let markers: [String]

    public init(names: Set<String>, markers: [String]) {
        self.names = names
        self.markers = markers
    }

    public init(_ rule: Rule) {
        self.init(names: Set(rule.detect.names ?? []), markers: rule.detect.markers ?? [])
    }

    /// The names that are artifacts in a directory holding `entries`.
    static func artifactNames(among entries: [String], shapes: [ArtifactShape]) -> Set<String> {
        var result: Set<String> = []
        for shape in shapes where entries.contains(where: shape.names.contains) {
            let marked = shape.markers.contains { marker in entries.contains { ArtifactMarker.matches(marker, name: $0) } }
            if marked { result.formUnion(shape.names) }
        }
        return result
    }
}

/// Reads the few facts about a project that the pruned scan tree does not hold: whether a small
/// marker file exists and when the project's own files last changed.
/// Implementations only read metadata and never change anything.
public protocol ArtifactProjectProbing: Sendable {
    /// Whether something exists at `url`. A symbolic link counts as itself and is not followed.
    func entryExists(at url: URL) -> Bool
    /// The names of the entries directly in `directory`, for markers given as a suffix such as
    /// `*.csproj`. Empty when it cannot be listed.
    func entryNames(in directory: URL) -> [String]
    /// The newest modification time among the regular files of `project`. Entries named in
    /// `skipping` are neither counted nor entered, and neither are the directories that
    /// `artifacts` name where a marker of the same shape lies next to them. A directory that
    /// only shares a name with an artifact, such as a hand-written `bin` or `build`, counts as
    /// the project's own. Nil when it cannot be told.
    func newestChange(in project: URL, skipping: Set<String>, artifacts: [ArtifactShape]) -> Date?
}

extension ArtifactProjectProbing {
    /// The newest change with nothing left out but the entries named in `skipping`.
    public func newestChange(in project: URL, skipping: Set<String>) -> Date? {
        newestChange(in: project, skipping: skipping, artifacts: [])
    }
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

    public func entryNames(in directory: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    public func newestChange(in project: URL, skipping: Set<String>, artifacts: [ArtifactShape]) -> Date? {
        var rootInfo = stat()
        guard lstat(project.path, &rootInfo) == 0, rootInfo.st_mode & S_IFMT == S_IFDIR else { return nil }
        var newest: Date?
        var seen = 0
        var stack = [project.path]
        while let directory = stack.popLast() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { continue }
            let artifactNames = ArtifactShape.artifactNames(among: names, shapes: artifacts)
            for name in names where !skipping.contains(name) && !artifactNames.contains(name) {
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
