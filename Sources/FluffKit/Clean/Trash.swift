import Foundation

/// Moves an item to the Trash. Injected so tests never put anything in the real Trash.
public protocol TrashMoving: Sendable {
    /// Moves `item` to the Trash and returns where it ended up. A symlink is moved itself,
    /// never what it points to.
    func moveToTrash(_ item: URL) throws -> URL
}

public enum TrashError: Error, Sendable, Equatable {
    /// The system moved the item but did not say where to.
    case locationUnknown
}

/// The user's Trash, through `FileManager.trashItem`.
public struct TrashFileManagerMover: TrashMoving {
    public init() {}

    public func moveToTrash(_ item: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: item, resultingItemURL: &resulting)
        guard let location = resulting as URL? else { throw TrashError.locationUnknown }
        return location
    }
}

/// Why an item could not be put back.
public enum TrashRestoreError: Error, Sendable, Equatable {
    /// The entry is not a completed move to the Trash, or it was restored already.
    case notRestorable
    /// Nothing is at the recorded Trash location any more.
    case trashedItemMissing
    /// The item at the recorded Trash location is not the one that was trashed.
    case trashedItemChanged
    /// Something exists at the original path. It is never overwritten.
    case destinationExists
    case moveFailed(String)
    /// The restore could not be recorded, so it was not attempted.
    case logUnavailable
}

/// Puts an item back from the Trash to the path it was trashed from, using what the action
/// log recorded. Moves one item, never overwrites and never deletes.
public struct TrashRestorer: Sendable {
    let log: ActionLog
    let now: @Sendable () -> Date

    public init(log: ActionLog, now: @escaping @Sendable () -> Date = { Date() }) {
        self.log = log
        self.now = now
    }

    /// Moves the item of a trash entry back and records it. Returns the path it is at again.
    @discardableResult
    public func restore(_ entry: ActionLogEntry) throws(TrashRestoreError) -> URL {
        guard entry.isTrashed, let trashPath = entry.trashPath, let originalPath = entry.path else {
            throw TrashRestoreError.notRestorable
        }
        let known: [ActionLogEntry]
        do {
            known = try log.entries()
            try log.prepare()
        } catch {
            throw TrashRestoreError.logUnavailable
        }
        guard !known.contains(where: { $0.method == .restore && $0.result == .done && $0.restores == entry.id }) else {
            throw TrashRestoreError.notRestorable
        }

        var trashed = stat()
        guard lstat(trashPath, &trashed) == 0 else {
            throw TrashRestoreError.trashedItemMissing
        }
        if let inode = entry.inode, inode != UInt64(trashed.st_ino) {
            throw TrashRestoreError.trashedItemChanged
        }
        var existing = stat()
        guard lstat(originalPath, &existing) != 0 else {
            throw TrashRestoreError.destinationExists
        }

        do throws(TrashRestoreError) {
            try Self.move(from: trashPath, to: originalPath)
        } catch {
            if case .moveFailed(let message) = error {
                record(entry, result: .failed, detail: message)
            }
            throw error
        }
        record(entry, result: .done, detail: nil)
        return URL(fileURLWithPath: originalPath)
    }

    /// Renames without replacing: the kernel refuses when the destination exists, so nothing
    /// that appears there after the check above can be overwritten.
    private static func move(from source: String, to destination: String) throws(TrashRestoreError) {
        let parent = (destination as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        } catch {
            throw TrashRestoreError.moveFailed("original folder cannot be created")
        }
        guard renamex_np(source, destination, UInt32(RENAME_EXCL)) != 0 else { return }
        let code = errno
        if code == EEXIST {
            throw TrashRestoreError.destinationExists
        }
        throw TrashRestoreError.moveFailed("rename failed, errno \(code)")
    }

    private func record(_ entry: ActionLogEntry, result: ActionLogResult, detail: String?) {
        try? log.append(
            ActionLogEntry(
                time: now(),
                actionID: nil,
                ruleID: entry.ruleID,
                method: .restore,
                path: entry.path,
                estimatedBytes: entry.estimatedBytes,
                bytes: entry.bytes,
                result: result,
                detail: detail,
                trashPath: entry.trashPath,
                inode: entry.inode,
                restores: entry.id
            )
        )
    }
}
