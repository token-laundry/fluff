import Foundation

/// What a line of the action log records as done to a target.
public enum ActionLogMethod: String, Sendable, Codable, CaseIterable {
    case delete
    case trash
    case command
    /// A linked git worktree was removed with `git worktree remove`. The line holds the
    /// worktree in `path` and the command that was run in `command`.
    case gitWorktree = "git-worktree"
    /// An item was moved back from the Trash to where it came from.
    case restore

    public init(_ method: RemovalMethod) {
        switch method {
        case .delete: self = .delete
        case .trash: self = .trash
        case .command: self = .command
        case .gitWorktree: self = .gitWorktree
        }
    }
}

/// How a logged action ended.
public enum ActionLogResult: String, Sendable, Codable, CaseIterable {
    /// The action was carried out.
    case done
    /// Dry run: the action passed every check and would have been carried out. Nothing changed.
    case planned
    /// The guard refused the target. Nothing changed.
    case refused
    /// The action was attempted and did not complete.
    case failed
}

/// One line of `actions.jsonl`.
public struct ActionLogEntry: Sendable, Codable, Equatable, Identifiable {
    /// Unique per line.
    public let id: UUID
    public let time: Date
    /// The `CleanAction` this line is about. Nil for a restore.
    public let actionID: UUID?
    public let ruleID: String
    public let method: ActionLogMethod
    /// The path acted on: the real location when the guard allowed it, otherwise the path as
    /// planned. For a restore, the path the item was moved back to. Nil for a command.
    public let path: String?
    /// Executable name and arguments. Nil for a path, except a `git-worktree` line, which
    /// holds the path and the git command that removed it.
    public let command: [String]?
    /// Size seen at scan time, as shown to the user.
    public let estimatedBytes: Int64
    /// Measured size. For a path, the allocated bytes read right before the action. For a
    /// command, the change in the volume's free space around it. Nil when nothing was measured.
    public let bytes: Int64?
    public let result: ActionLogResult
    /// The `RefusalReason` when `result` is `refused`.
    public let reason: String?
    /// Why it was refused or what failed. For reading, never for matching.
    public let detail: String?
    /// True on every line written by a dry run.
    public let dryRun: Bool
    /// Where the item went in the Trash. For a restore, where it was taken from.
    public let trashPath: String?
    /// Inode of the item. A restore checks it, so another item of the same name in the Trash
    /// is never put back in its place.
    public let inode: UInt64?
    /// For a restore: the `id` of the trash line it undoes.
    public let restores: UUID?

    public init(
        id: UUID = UUID(),
        time: Date,
        actionID: UUID?,
        ruleID: String,
        method: ActionLogMethod,
        path: String? = nil,
        command: [String]? = nil,
        estimatedBytes: Int64,
        bytes: Int64? = nil,
        result: ActionLogResult,
        reason: String? = nil,
        detail: String? = nil,
        dryRun: Bool = false,
        trashPath: String? = nil,
        inode: UInt64? = nil,
        restores: UUID? = nil
    ) {
        self.id = id
        self.time = time
        self.actionID = actionID
        self.ruleID = ruleID
        self.method = method
        self.path = path
        self.command = command
        self.estimatedBytes = estimatedBytes
        self.bytes = bytes
        self.result = result
        self.reason = reason
        self.detail = detail
        self.dryRun = dryRun
        self.trashPath = trashPath
        self.inode = inode
        self.restores = restores
    }
}

public enum ActionLogError: Error, Sendable, Equatable {
    /// The log file or its directory could not be created, opened or written.
    case notWritable(String)
}

/// The append-only record of everything the delete engine did: one JSON object per line.
///
/// Lines are only ever added. Nothing in here rewrites, truncates or removes the file.
public struct ActionLog: Sendable {
    /// The log file. Tests pass a file inside a temporary directory.
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `~/Library/Logs/Fluff/actions.jsonl` for `home`.
    public static func defaultFileURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Logs/Fluff/actions.jsonl", isDirectory: false)
    }

    /// Creates the directory and the file when missing and checks the file opens for appending.
    /// The executor calls this before it touches anything, and does nothing when it throws.
    public func prepare() throws(ActionLogError) {
        try write(Data())
    }

    /// Appends one line. Starts a new line first when the file does not end with one, so a
    /// truncated last line cannot swallow the new entry.
    public func append(_ entry: ActionLogEntry) throws(ActionLogError) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var line: Data
        do {
            line = try encoder.encode(entry)
        } catch {
            throw ActionLogError.notWritable("entry cannot be encoded")
        }
        line.append(UInt8(ascii: "\n"))
        try write(line)
    }

    /// Every readable entry, oldest first. A missing file is an empty log. Lines that do not
    /// decode are skipped, so one damaged line does not hide the rest.
    public func entries() throws -> [ActionLogEntry] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        return Self.decode(try Data(contentsOf: fileURL))
    }

    public static func decode(_ data: Data) -> [ActionLogEntry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: UInt8(ascii: "\n")).compactMap { line in
            try? decoder.decode(ActionLogEntry.self, from: Data(line))
        }
    }

    /// Trash entries that can still be put back: carried out, not a dry run, not restored
    /// since, and the item is still where the Trash put it. Oldest first.
    public func restorableEntries() throws -> [ActionLogEntry] {
        Self.restorable(in: try entries())
    }

    static func restorable(in entries: [ActionLogEntry]) -> [ActionLogEntry] {
        let restored = Set(
            entries.filter { $0.method == .restore && $0.result == .done }.compactMap(\.restores)
        )
        return entries.filter { entry in
            guard entry.isTrashed, !restored.contains(entry.id), let trashPath = entry.trashPath else { return false }
            var info = stat()
            return lstat(trashPath, &info) == 0
        }
    }

    // MARK: - Private

    /// Opens for appending, creating the file with owner-only access, and writes `data` in one call.
    private func write(_ data: Data) throws(ActionLogError) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
        } catch {
            throw ActionLogError.notWritable("log directory cannot be created")
        }
        let descriptor = open(fileURL.path, O_RDWR | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw ActionLogError.notWritable("log file cannot be opened, errno \(errno)")
        }
        defer { close(descriptor) }
        guard !data.isEmpty else { return }

        var bytes = data
        let size = lseek(descriptor, 0, SEEK_END)
        if size > 0 {
            var last: UInt8 = 0
            if pread(descriptor, &last, 1, size - 1) == 1, last != UInt8(ascii: "\n") {
                bytes.insert(UInt8(ascii: "\n"), at: 0)
            }
        }
        let written = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        guard written == bytes.count else {
            throw ActionLogError.notWritable("log file cannot be written, errno \(errno)")
        }
    }
}

extension ActionLogEntry {
    /// A real, completed move to the Trash with a recorded location.
    public var isTrashed: Bool {
        method == .trash && result == .done && !dryRun && trashPath != nil && path != nil
    }
}
