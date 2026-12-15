import Foundation
import Testing

@testable import FluffKit

@Suite struct DuplicateFinderTests {
    private let edge = DuplicateFinder.edgeBlockBytes

    private func finder(_ reader: any DuplicateFileReading = PosixDuplicateFileReader(), minimumBytes: Int64 = 1) -> DuplicateFinder {
        DuplicateFinder(reader: reader, minimumBytes: minimumBytes)
    }

    private func names(_ group: DuplicateGroup) -> [String] { group.copies.map(\.url.lastPathComponent) }

    @Test func equalFilesFormAGroup() async throws {
        let files = try DuplicateFiles()
        let data = DuplicateFiles.content(edge * 3 + 17)
        let a = try files.write("one/a.bin", data)
        let b = try files.write("two/b.bin", data)
        let c = try files.write("three/c.bin", data)
        let other = try files.write("other.bin", DuplicateFiles.content(500))

        let result = try await finder().find([c, other, b, a])
        #expect(result.skipped.isEmpty)
        let group = try #require(result.groups.first)
        #expect(result.groups.count == 1)
        #expect(names(group) == ["a.bin", "c.bin", "b.bin"], "sorted by path")
        #expect(group.logicalBytes == Int64(data.count))
        #expect(group.digest.count == 64)
        for copy in group.copies {
            #expect(copy.logicalBytes == Int64(data.count))
            #expect(copy.inode == files.home.inode(copy.url.path))
            #expect(copy.allocatedBytes >= Int64(data.count))
            #expect(copy.identity == FileStamp(inode: copy.inode, size: copy.logicalBytes, modified: copy.modified))
        }
        let allocated = group.copies.map(\.allocatedBytes)
        #expect(group.reclaimableBytes == allocated.reduce(0, +) - allocated.min()!)
        #expect(result.reclaimableBytes == group.reclaimableBytes)
    }

    @Test func sameSizeWithDifferentContentIsNotAGroup() async throws {
        let files = try DuplicateFiles()
        let a = try files.write("a.bin", DuplicateFiles.content(edge * 3))
        let b = try files.write("b.bin", DuplicateFiles.content(edge * 3, changes: [0: 9]))
        let reader = ProbeReader()
        let result = try await finder(reader).find([a, b])
        #expect(result.groups.isEmpty)
        #expect(result.skipped.isEmpty)
        #expect(reader.reads.allSatisfy { $0.offset == 0 && !$0.whole }, "the first block tells them apart, nothing else is read")
    }

    @Test func filesThatDifferOnlyInTheLastBlockAreNotAGroup() async throws {
        let files = try DuplicateFiles()
        let size = edge * 3
        let a = try files.write("a.bin", DuplicateFiles.content(size))
        let b = try files.write("b.bin", DuplicateFiles.content(size, changes: [size - 1: 9]))
        let reader = ProbeReader()
        let result = try await finder(reader).find([a, b])
        #expect(result.groups.isEmpty)
        #expect(reader.reads.contains { $0.offset == Int64(size - edge) }, "the last block was read")
        #expect(!reader.reads.contains { $0.whole }, "the last block tells them apart before the whole file is hashed")
    }

    @Test func filesThatDifferOnlyInTheMiddleAreNotAGroup() async throws {
        let files = try DuplicateFiles()
        let size = edge * 3
        let a = try files.write("a.bin", DuplicateFiles.content(size))
        let b = try files.write("b.bin", DuplicateFiles.content(size, changes: [size / 2: 9]))
        let reader = ProbeReader()
        let result = try await finder(reader).find([a, b])
        #expect(result.groups.isEmpty)
        #expect(reader.reads.filter(\.whole).count == 2)
    }

    @Test func aFileShorterThanOneBlockIsComparedToo() async throws {
        let files = try DuplicateFiles()
        let a = try files.write("a.txt", Data("same".utf8))
        let b = try files.write("b.txt", Data("same".utf8))
        let c = try files.write("c.txt", Data("sama".utf8))
        let result = try await finder().find([a, b, c])
        #expect(result.groups.map(names) == [["a.txt", "b.txt"]])
    }

    @Test func hardLinksAreOneFile() async throws {
        let files = try DuplicateFiles()
        let data = DuplicateFiles.content(4000)
        let a = try files.write("a.bin", data)
        let link = try files.hardLink("links/a-link.bin", to: a)
        let reader = ProbeReader()
        let onlyLinks = try await finder(reader).find([a, link])
        #expect(onlyLinks.groups.isEmpty)
        #expect(reader.reads.isEmpty, "two names of one inode are never read")

        let copy = try files.write("copy.bin", data)
        let result = try await finder().find([a, link, copy])
        #expect(result.groups.map(names) == [["a.bin", "copy.bin"]])
    }

    @Test func filesBelowTheMinimumSizeTakeNoPart() async throws {
        let files = try DuplicateFiles()
        let small = [try files.write("s1.bin", DuplicateFiles.content(999)), try files.write("s2.bin", DuplicateFiles.content(999))]
        let large = [try files.write("l1.bin", DuplicateFiles.content(1000)), try files.write("l2.bin", DuplicateFiles.content(1000))]
        let result = try await finder(minimumBytes: 1000).find(small + large)
        #expect(result.groups.map(names) == [["l1.bin", "l2.bin"]])
        #expect(DuplicateFinder.minimumBytes >= FileCandidates.scanFloorBytes)
    }

    @Test func emptyFilesDirectoriesAndSymlinksTakeNoPart() async throws {
        let files = try DuplicateFiles()
        let a = try files.write("a.bin", Data())
        let b = try files.write("b.bin", Data())
        let real = try files.write("real.bin", DuplicateFiles.content(100))
        let link = URL(fileURLWithPath: try files.home.link(files.home.h("link.bin"), to: real.path))
        let directory = URL(fileURLWithPath: try files.home.dir(files.home.h("folder")))
        let result = try await finder().find([a, b, real, link, directory])
        #expect(result.groups.isEmpty)
        #expect(result.skipped.isEmpty)
    }

    @Test func anUnreadableFileIsSkippedAndReported() async throws {
        let files = try DuplicateFiles()
        let data = DuplicateFiles.content(5000)
        let a = try files.write("a.bin", data)
        let b = try files.write("b.bin", data)
        let locked = try files.write("locked.bin", data)
        let missing = URL(fileURLWithPath: files.home.h("missing.bin"))
        chmod(locked.path, 0)
        defer { chmod(locked.path, 0o600) }

        let result = try await finder().find([a, b, locked, missing])
        #expect(result.groups.map(names) == [["a.bin", "b.bin"]])
        #expect(
            result.skipped == [
                DuplicateSkippedFile(url: locked, reason: .unreadable), DuplicateSkippedFile(url: missing, reason: .unreadable),
            ])
    }

    @Test func aReadFailureAtAnyStepIsNotFatal() async throws {
        let files = try DuplicateFiles()
        let data = DuplicateFiles.content(edge * 2)
        let urls = try ["a.bin", "b.bin", "broken.bin", "gone.bin"].map { try files.write($0, data) }
        let log = ProgressLog()
        let reader = ProbeReader(failInfo: ["gone.bin"], failRead: ["broken.bin"])
        let result = try await finder(reader).find(urls, progress: log.add)
        #expect(result.groups.map(names) == [["a.bin", "b.bin"]])
        #expect(result.skipped.map(\.url.lastPathComponent) == ["broken.bin", "gone.bin"])
        #expect(result.skipped.allSatisfy { $0.reason == .unreadable })
        let last = try #require(log.all.last)
        #expect(last.totalFiles == 3)
        #expect(last.filesHashed == 3)
        #expect(last.bytesHashed == last.totalBytes)
    }

    @Test func progressCountsOnlyFilesThatShareASizeAndReachesTheTotals() async throws {
        let files = try DuplicateFiles()
        let size = edge * 2
        let urls = [
            try files.write("a.bin", DuplicateFiles.content(size)),
            try files.write("b.bin", DuplicateFiles.content(size)),
            try files.write("c.bin", DuplicateFiles.content(size, changes: [0: 1])),
            try files.write("alone.bin", DuplicateFiles.content(size + 1)),
        ]
        let log = ProgressLog()
        _ = try await finder().find(urls, progress: log.add)
        let first = try #require(log.all.first)
        let last = try #require(log.all.last)
        #expect(first == DuplicateProgress(filesHashed: 0, bytesHashed: 0, totalFiles: 3, totalBytes: Int64(size * 3)))
        #expect(last == DuplicateProgress(filesHashed: 3, bytesHashed: Int64(size * 3), totalFiles: 3, totalBytes: Int64(size * 3)))
        for (earlier, later) in zip(log.all, log.all.dropFirst()) {
            #expect(later.filesHashed >= earlier.filesHashed)
            #expect(later.bytesHashed >= earlier.bytesHashed)
        }
    }

    @Test func cancellationStopsTheSearch() async throws {
        let files = try DuplicateFiles()
        let data = DuplicateFiles.content(edge * 2)
        let urls = [try files.write("a.bin", data), try files.write("b.bin", data)]
        let reader = ProbeReader(cancelOnRead: true)
        let search = finder(reader)
        let task = Task { try await search.find(urls) }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(reader.reads.count == 1, "nothing is read after the cancellation")

        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await DuplicateFinder(minimumBytes: 1).find(urls)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }

    @Test func groupsAreSortedByWhatTheyCanFree() async throws {
        let files = try DuplicateFiles()
        let small = DuplicateFiles.content(10_000, fill: 1)
        let large = DuplicateFiles.content(300_000, fill: 2)
        let urls = [
            try files.write("s1.bin", small), try files.write("s2.bin", small),
            try files.write("l1.bin", large), try files.write("l2.bin", large),
        ]
        let result = try await finder().find(urls)
        #expect(result.groups.map(names) == [["l1.bin", "l2.bin"], ["s1.bin", "s2.bin"]])
        #expect(result.groups[0].reclaimableBytes > result.groups[1].reclaimableBytes)
    }

    @Test func recheckDetectsAChangedFile() async throws {
        let files = try DuplicateFiles()
        let data = DuplicateFiles.content(5000)
        let urls = try ["a.bin", "b.bin", "c.bin", "d.bin", "e.bin"].map { try files.write($0, data) }
        let search = finder()
        let group = try #require(try await search.find(urls).groups.first)
        #expect(group.copies.allSatisfy(search.isUnchanged))

        // Same size, other time.
        try files.setModified(urls[0], Date(timeIntervalSince1970: 1_000_000))
        // Other size.
        try files.write("b.bin", DuplicateFiles.content(5001))
        // Same content and time, but a new file under the old name.
        let modified = group.copies[2].modified
        try FileManager.default.moveItem(at: urls[2], to: URL(fileURLWithPath: files.home.h("c-moved.bin")))
        try files.write("c.bin", data)
        try files.setModified(urls[2], modified)
        // Gone.
        try FileManager.default.moveItem(at: urls[3], to: URL(fileURLWithPath: files.home.h("d-moved.bin")))

        #expect(group.copies.map(search.isUnchanged) == [false, false, false, false, true])
    }

    @Test func candidatesComeFromTheScanWithTheSameExclusions() {
        let home = FileTree.home
        let size = DuplicateFinder.minimumBytes
        let tree = FileTree.tree([
            ("Movies/a.mov", size, 1), ("Movies/tiny.mov", size - 1, 1), ("Library/Caches/b.bin", size, 1), (".cache/c.bin", size, 1),
            ("Apps/Tool.app/Contents/d.bin", size, 1), ("Models/e.bin", size, 1),
        ])
        let urls = DuplicateFinder.candidates(in: tree, matched: [home.appendingPathComponent("Models")], home: home)
        #expect(urls.map(\.lastPathComponent) == ["a.mov"])
    }
}

@Suite struct DuplicateSelectionTests {
    private func copy(_ name: String, modified: TimeInterval) -> DuplicateCopy {
        DuplicateCopy(
            url: URL(fileURLWithPath: "/Users/sample/\(name)"), allocatedBytes: 4096,
            identity: FileStamp(inode: UInt64(name.hashValue.magnitude), size: 4000, modified: Date(timeIntervalSince1970: modified)))
    }

    private func group(_ digest: String, _ copies: [DuplicateCopy]) -> DuplicateGroup {
        DuplicateGroup(digest: digest, logicalBytes: 4000, copies: copies)
    }

    @Test func keepNewestAndKeepOldestRemoveTheOthers() {
        let g = group("x", [copy("a", modified: 200), copy("b", modified: 300), copy("c", modified: 100)])
        #expect(DuplicateSelection.kept(in: g, strategy: .keepNewest)?.url.lastPathComponent == "b")
        #expect(DuplicateSelection.copiesToRemove(in: g, strategy: .keepNewest).map(\.url.lastPathComponent) == ["a", "c"])
        #expect(DuplicateSelection.kept(in: g, strategy: .keepOldest)?.url.lastPathComponent == "c")
        #expect(DuplicateSelection.copiesToRemove(in: g, strategy: .keepOldest).map(\.url.lastPathComponent) == ["a", "b"])
    }

    @Test func aSelectionHelperNeverRemovesEveryCopy() throws {
        let groups = [
            group("same-date", [copy("a", modified: 100), copy("b", modified: 100), copy("c", modified: 100)]),
            group("pair", [copy("d", modified: 1), copy("e", modified: 2)]),
            group("single", [copy("f", modified: 1)]),
            group("empty", []),
        ]
        for strategy in DuplicateKeepStrategy.allCases {
            for g in groups {
                let removed = DuplicateSelection.copiesToRemove(in: g, strategy: strategy)
                #expect(removed.count == max(0, g.copies.count - 1), "\(g.digest) \(strategy)")
                try DuplicateSelection.validate(removed.map(\.url), in: groups)
            }
        }
        #expect(DuplicateSelection.copiesToRemove(in: groups[0], strategy: .keepNewest).map(\.url.lastPathComponent) == ["b", "c"])
    }

    @Test func validationRejectsASelectionThatRemovesEveryCopyOfAGroup() throws {
        let first = group("first", [copy("a", modified: 1), copy("b", modified: 2)])
        let second = group("second", [copy("c", modified: 1), copy("d", modified: 2)])
        let groups = [first, second]
        let url: (String) -> URL = { URL(fileURLWithPath: "/Users/sample/\($0)") }

        try DuplicateSelection.validate([], in: groups)
        try DuplicateSelection.validate([url("a"), url("c"), url("unrelated")], in: groups)
        #expect(DuplicateSelection.groupsLosingEveryCopy([url("a"), url("b"), url("c")], in: groups) == [first])
        #expect(throws: DuplicateSelectionError(groups: [first])) {
            try DuplicateSelection.validate([url("b"), url("a"), url("d")], in: groups)
        }
        #expect(throws: DuplicateSelectionError(groups: [first, second])) {
            try DuplicateSelection.validate(["a", "b", "c", "d"].map(url), in: groups)
        }
    }
}

@Suite struct ManualRefusalTests {
    @Test func theGuardSaysWhichFilesAreViewOnlyAndChangesNothing() throws {
        let home = try FakeHome()
        let homeURL = URL(fileURLWithPath: home.home)
        let safetyGuard = home.makeGuard()
        func item(_ relative: String, inode: UInt64?? = nil) throws -> Item {
            let path = try home.file(home.h(relative))
            return Item(url: URL(fileURLWithPath: path), bytes: 1, inode: inode ?? home.inode(path), modified: nil)
        }
        func refusal(_ item: Item, with other: FluffKit.Guard? = nil) -> RefusalReason? {
            ManualTrash.refusal(for: item, home: homeURL, safetyGuard: other ?? safetyGuard)
        }

        let movie = try item("Movies/old.mov")
        #expect(refusal(movie) == nil)
        #expect(refusal(try item("Documents/report.pdf")) == .denylisted)
        #expect(refusal(try item("Pictures/a.heic")) == .denylisted)
        #expect(refusal(try item("Movies/changed.mov", inode: 1)) == .identityChanged)
        #expect(refusal(try item("Movies/unknown.mov", inode: .some(nil))) == .identityChanged)
        #expect(refusal(Item(url: URL(fileURLWithPath: home.o("x.bin")), bytes: 1, inode: 1, modified: nil)) == .outsideHome)

        try home.dir(home.h("work/repo/.git"))
        let tracked = try item("work/repo/big.bin")
        #expect(refusal(tracked, with: home.makeGuard(git: FakeGit(.success(true)))) == .containsGitTrackedFiles)

        // Asking left every file where it was and wrote no log.
        #expect(FileManager.default.fileExists(atPath: movie.url.path))
        #expect(FileManager.default.fileExists(atPath: tracked.url.path))
        #expect(!FileManager.default.fileExists(atPath: home.h("Library")))
    }
}
