import Foundation
import Testing

@testable import FluffKit

/// The only tests that use the real Trash, because `FileManager.trashItem` cannot be pointed
/// elsewhere. They trash only entries inside a temporary directory they created, and move
/// each one back out of the Trash before they end, so nothing of theirs stays there.
@Suite(.serialized) struct RealTrashTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fluff-trash-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func inode(_ url: URL) -> UInt64? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    @Test func movesAFolderToTheTrashAndItCanBeMovedBack() throws {
        let base = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = base.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("file"))
        let before = inode(folder)

        let trashed = try TrashFileManagerMover().moveToTrash(folder)
        defer { if FileManager.default.fileExists(atPath: trashed.path) { try? FileManager.default.moveItem(at: trashed, to: base.appendingPathComponent("leftover-" + UUID().uuidString)) } }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(inode(trashed) == before, "the same folder is in the Trash")

        try FileManager.default.moveItem(at: trashed, to: folder)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("file").path))
    }

    /// A symlink to a directory is the risky case: only the link may move, never what it points to.
    @Test func trashingASymlinkToADirectoryMovesTheLinkOnly() throws {
        let base = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let real = base.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: real.appendingPathComponent("file"))
        let link = base.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "real")
        let linkInode = inode(link)
        let realInode = inode(real)

        // The URL the executor builds for a symlink: not marked as a directory.
        let trashed = try TrashFileManagerMover().moveToTrash(URL(fileURLWithPath: link.path, isDirectory: false))
        defer { if (try? FileManager.default.attributesOfItem(atPath: trashed.path)) != nil { try? FileManager.default.moveItem(at: trashed, to: base.appendingPathComponent("leftover-" + UUID().uuidString)) } }

        #expect(inode(link) == nil, "the link is gone from its place")
        #expect(inode(trashed) == linkInode, "the link itself is in the Trash")
        #expect(inode(real) == realInode, "the directory it pointed to did not move")
        #expect(FileManager.default.fileExists(atPath: real.appendingPathComponent("file").path))

        try FileManager.default.moveItem(at: trashed, to: link)
        #expect(inode(link) == linkInode)
    }
}
