import Darwin
import Foundation
import Testing

@testable import FluffKit

/// A directory under the system temporary directory that the test created and removes again.
final class Fixture {
    let root: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory
        root = base.appendingPathComponent("fluff-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    deinit {
        // Restore permissions first so the removal can reach every entry. Only ever touches `root`.
        if let walker = FileManager.default.enumerator(atPath: root.path) {
            _ = chmod(root.path, 0o755)
            while let relative = walker.nextObject() as? String {
                let path = root.appendingPathComponent(relative).path
                var info = stat()
                if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR {
                    _ = chmod(path, 0o755)
                }
            }
        }
        _ = chmod(root.path, 0o755)
        precondition(root.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        try? FileManager.default.removeItem(at: root)
    }

    func url(_ relative: String) -> URL {
        root.appendingPathComponent(relative)
    }

    func directory(_ relative: String) throws {
        try FileManager.default.createDirectory(at: url(relative), withIntermediateDirectories: true)
    }

    func file(_ relative: String, bytes: Int) throws {
        let target = url(relative)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(count: bytes)
        // Non-zero content so nothing can be stored compressed or sparse.
        data.withUnsafeMutableBytes { raw in
            for index in stride(from: 0, to: raw.count, by: 512) { raw[index] = UInt8(truncatingIfNeeded: index / 512 + 1) }
        }
        try data.write(to: target)
    }

    func symlink(_ relative: String, to destination: String) throws {
        try FileManager.default.createSymbolicLink(atPath: url(relative).path, withDestinationPath: destination)
    }

    func hardLink(_ relative: String, to existing: String) throws {
        try FileManager.default.linkItem(at: url(existing), to: url(relative))
    }

    /// Kilobytes reported by `du -sk`.
    func duKilobytes() throws -> Int64 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-sk", root.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return Int64(text.split(separator: "\t").first ?? "") ?? -1
    }
}

func runScan(_ root: URL, mode: ScanMode = .full, options: DiskScanner.Options = .init()) async -> (SizeTree?, [ScanEvent]) {
    var events: [ScanEvent] = []
    var tree: SizeTree?
    for await event in DiskScanner(options: options).scan(root, mode: mode) {
        events.append(event)
        if case .finished(let result) = event { tree = result }
    }
    return (tree, events)
}

extension SizeNode {
    func find(_ path: String) -> SizeNode? {
        if url.path == path { return self }
        for child in children {
            if let found = child.find(path) { return found }
        }
        return nil
    }
}

@Suite struct ScannerTests {
    @Test(arguments: [true, false])
    func totalMatchesDu(useBulk: Bool) async throws {
        let fixture = try Fixture()
        for dir in 0..<20 {
            for file in 0..<15 {
                try fixture.file("d\(dir)/sub/f\(file)", bytes: 1_000 + dir * 7_919 + file * 3_301)
            }
        }
        try fixture.file("big/blob", bytes: 3_000_000)
        try fixture.directory("empty")

        let (tree, events) = await runScan(fixture.root, options: .init(useBulkAttributes: useBulk))
        let result = try #require(tree)
        let du = try fixture.duKilobytes()
        let scannedKB = Double(result.root.bytes) / 1024
        #expect(abs(scannedKB - Double(du)) <= Double(du) * 0.01, "scanner \(scannedKB) KB, du \(du) KB")
        #expect(result.skipped.isEmpty)
        #expect(events.contains { if case .progress = $0 { return true } else { return false } })
        if case .finished = events.last {} else { Issue.record("last event is not .finished") }
    }

    @Test func bulkAndFallbackReadersAgree() throws {
        let fixture = try Fixture()
        try fixture.file("a", bytes: 10_000)
        try fixture.file("dir/b", bytes: 5_000)
        try fixture.symlink("link", to: "a")
        try fixture.hardLink("hard", to: "a")

        guard case .entries(let bulk, let device) = BulkDirectoryReader.read(path: fixture.root.path, expectedDevice: nil, useBulk: true),
            case .entries(let fallback, let fallbackDevice) = BulkDirectoryReader.read(path: fixture.root.path, expectedDevice: nil, useBulk: false)
        else {
            Issue.record("listing failed")
            return
        }
        #expect(device == fallbackDevice)
        let sortedBulk = bulk.sorted { $0.name < $1.name }
        let sortedFallback = fallback.sorted { $0.name < $1.name }
        #expect(sortedBulk.map(\.name) == ["a", "dir", "hard", "link"])
        #expect(sortedBulk.map(\.name) == sortedFallback.map(\.name))
        #expect(sortedBulk.map(\.inode) == sortedFallback.map(\.inode))
        #expect(sortedBulk.map(\.kind) == sortedFallback.map(\.kind))
        #expect(sortedBulk.map(\.allocatedBytes) == sortedFallback.map(\.allocatedBytes))
        #expect(sortedBulk.map(\.linkCount) == sortedFallback.map(\.linkCount))
        #expect(sortedBulk.first { $0.name == "a" }?.linkCount == 2)
        #expect(sortedBulk.first { $0.name == "link" }?.kind == .symlink)
    }

    @Test func hardLinksAreCountedOnce() async throws {
        let fixture = try Fixture()
        try fixture.file("one/data", bytes: 2_000_000)
        try fixture.directory("two")
        try fixture.hardLink("two/data-link", to: "one/data")
        try fixture.hardLink("one/data-link-same-dir", to: "one/data")

        let (tree, _) = await runScan(fixture.root)
        let result = try #require(tree)
        var info = stat()
        #expect(lstat(fixture.url("one/data").path, &info) == 0)
        let allocated = Int64(info.st_blocks) * 512
        #expect(result.root.bytes == allocated)
        let du = try fixture.duKilobytes()
        #expect(abs(Double(result.root.bytes) / 1024 - Double(du)) <= Double(du) * 0.01)
    }

    @Test func symlinksAreNeverFollowed() async throws {
        let fixture = try Fixture()
        let outside = try Fixture()
        try outside.file("large", bytes: 4_000_000)
        try fixture.file("real", bytes: 50_000)
        try fixture.directory("loop")
        try fixture.symlink("loop/self", to: ".")
        try fixture.symlink("loop/up", to: "..")
        try fixture.symlink("a", to: "b")
        try fixture.symlink("b", to: "a")
        try fixture.symlink("outside", to: outside.root.path)
        try fixture.symlink("outside-file", to: outside.url("large").path)

        let (tree, _) = await runScan(fixture.root)
        let result = try #require(tree)
        #expect(result.root.bytes < 1_000_000)
        #expect(result.skipped.isEmpty)
        let du = try fixture.duKilobytes()
        #expect(abs(Double(result.root.bytes) / 1024 - Double(du)) <= max(Double(du) * 0.01, 4))
    }

    @Test func sparseFilesUseAllocatedSize() async throws {
        let fixture = try Fixture()
        let path = fixture.url("sparse").path
        let fd = open(path, O_CREAT | O_WRONLY, 0o644)
        #expect(fd >= 0)
        #expect(ftruncate(fd, 500_000_000) == 0)
        var byte: UInt8 = 1
        #expect(pwrite(fd, &byte, 1, 499_999_999) == 1)
        close(fd)

        let (tree, _) = await runScan(fixture.root)
        let result = try #require(tree)
        var info = stat()
        #expect(lstat(path, &info) == 0)
        #expect(info.st_size == 500_000_000)
        #expect(result.root.bytes == Int64(info.st_blocks) * 512)
        #expect(result.root.bytes < 10_000_000)
        let du = try fixture.duKilobytes()
        #expect(abs(Double(result.root.bytes) / 1024 - Double(du)) <= max(Double(du) * 0.01, 4))
    }

    @Test(.enabled(if: geteuid() != 0, "root can read any directory"))
    func unreadableDirectoriesAreSkippedNotEmpty() async throws {
        let fixture = try Fixture()
        try fixture.file("open/file", bytes: 20_000)
        try fixture.file("locked/inner/secret", bytes: 20_000)
        #expect(chmod(fixture.url("locked").path, 0o000) == 0)

        let (tree, events) = await runScan(fixture.root)
        let result = try #require(tree)
        let lockedPath = fixture.url("locked").path
        #expect(result.skipped == [SkippedPath(url: URL(fileURLWithPath: lockedPath, isDirectory: true), reason: .permissionDenied)])
        #expect(events.contains {
            if case .skipped(let item) = $0 { return item.url.path == lockedPath } else { return false }
        })
    }

    @Test func treeIsPrunedAndKeepsRequestedPaths() async throws {
        let fixture = try Fixture()
        try fixture.file("large/one", bytes: 1_500_000)
        try fixture.file("small/one", bytes: 10_000)
        try fixture.file("small/two", bytes: 10_000)
        try fixture.file("kept/tiny", bytes: 4_000)
        try fixture.file("kept/deeper/tiny", bytes: 4_000)

        let keep = fixture.url("kept/deeper/tiny")
        let (tree, _) = await runScan(fixture.root, options: .init(keepPaths: [keep]))
        let root = try #require(tree).root
        let path = { (relative: String) in fixture.url(relative).path }
        #expect(root.find(path("large")) != nil)
        #expect(root.find(path("large/one"))?.isDirectory == false)
        #expect(root.find(path("small")) == nil)
        #expect(root.find(path("kept/deeper/tiny")) != nil)
        #expect(root.find(path("kept/deeper")) != nil)
        #expect(root.find(path("kept/tiny")) == nil)
        #expect(root.children.first?.url.path == path("large"))
        let childSum = root.children.reduce(Int64(0)) { $0 + $1.bytes }
        #expect(root.bytes > childSum, "small directories still count toward the root")
    }

    @Test func quickModeScansOnlyTheGivenRoots() async throws {
        let fixture = try Fixture()
        try fixture.file("cache/a/blob", bytes: 30_000)
        try fixture.file("cache/b", bytes: 30_000)
        try fixture.file("other/blob", bytes: 3_000_000)
        try fixture.file("deep/nested/target/x", bytes: 10_000)

        let roots = [fixture.url("cache"), fixture.url("cache/a"), fixture.url("deep/nested/target"), fixture.url("missing")]
        let (tree, _) = await runScan(fixture.root, mode: .quick(roots: roots))
        let root = try #require(tree).root
        let path = { (relative: String) in fixture.url(relative).path }
        #expect(root.find(path("other")) == nil)
        #expect(root.find(path("missing")) == nil)
        let cache = try #require(root.find(path("cache")))
        let target = try #require(root.find(path("deep/nested/target")))
        #expect(root.find(path("deep/nested")) != nil)
        #expect(root.bytes == cache.bytes + target.bytes)
        #expect(cache.bytes >= 60_000)
        #expect(root.bytes < 1_000_000)
    }

    @Test func duplicateEntriesAreRemovedPerDirectory() {
        let entry = { (name: String, inode: UInt64) in
            DirectoryEntry(
                name: name, kind: .regular, allocatedBytes: 4096, inode: inode, linkCount: 2, flags: 0, modified: nil,
                isMountPoint: false)
        }
        let listing = [entry("a", 10), entry("b", 11), entry("a", 10), entry("a-link", 10), entry("b", 11)]
        let unique = BulkDirectoryReader.deduplicated(listing)
        #expect(unique.map(\.name) == ["a", "b", "a-link"])
    }

    @Test func datalessAndFirmlinkFlagsAreRead() {
        let dataless = DirectoryEntry(
            name: "x", kind: .directory, allocatedBytes: 0, inode: 1, linkCount: 1, flags: UInt32(SF_DATALESS),
            modified: nil, isMountPoint: false)
        #expect(dataless.isDataless)
        #expect(!dataless.isFirmlink)
    }

    @Test func mountPointsAreNotCrossed() async throws {
        // /dev is a separate devfs mount on every macOS system.
        let listing = BulkDirectoryReader.read(path: "/dev", expectedDevice: 0x7fff_fff0, useBulk: true)
        #expect(listing == .mountPoint)

        guard case .entries(let entries, _) = BulkDirectoryReader.read(path: "/", expectedDevice: nil) else {
            Issue.record("cannot list /")
            return
        }
        #expect(entries.first { $0.name == "dev" }?.isMountPoint == true)
    }

    @Test func missingRootFinishesWithSkip() async throws {
        let fixture = try Fixture()
        let (tree, _) = await runScan(fixture.url("does-not-exist"))
        let result = try #require(tree)
        #expect(result.root.bytes == 0)
        #expect(result.skipped.first?.reason == .readError)
    }

    @Test func cancellationEndsTheStream() async throws {
        let fixture = try Fixture()
        for dir in 0..<200 {
            try fixture.file("d\(dir)/f", bytes: 100)
        }
        let task = Task {
            var sawFinished = false
            for await event in DiskScanner(options: .init(maxConcurrentReads: 1, progressInterval: .zero)).scan(fixture.root, mode: .full) {
                if case .finished = event { sawFinished = true }
                break
            }
            return sawFinished
        }
        #expect(await task.value == false)
    }
}

@Suite struct ScannerBenchmark {
    @Test func entriesPerSecondOnGeneratedTree() async throws {
        let fixture = try Fixture()
        for dir in 0..<100 {
            for file in 0..<100 {
                try fixture.file("d\(dir)/f\(file)", bytes: 64)
            }
        }
        await report(root: fixture.root, label: "generated fixture")
    }

    /// Scans a real directory read only. Run with `FLUFF_BENCH_PATH=/some/dir swift test --filter ScannerBenchmark`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLUFF_BENCH_PATH"] != nil))
    func entriesPerSecondOnRealDirectory() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["FLUFF_BENCH_PATH"])
        await report(root: URL(fileURLWithPath: path), label: "real directory")
    }

    private func report(root: URL, label: String) async {
        let start = ContinuousClock.now
        var entries = 0
        var bytes: Int64 = 0
        var skipped = 0
        var options = DiskScanner.Options()
        if let reads = ProcessInfo.processInfo.environment["FLUFF_BENCH_READS"].flatMap(Int.init) {
            options.maxConcurrentReads = reads
        }
        for await event in DiskScanner(options: options).scan(root, mode: .full) {
            switch event {
            case .progress(let progress):
                entries = progress.entriesSeen
                bytes = progress.bytesSeen
            case .skipped:
                skipped += 1
            case .finished:
                break
            }
        }
        let elapsed = ContinuousClock.now - start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let rate = Int(Double(entries) / max(seconds, 1e-9))
        print(
            "scan benchmark (\(label)): \(entries) entries, \(bytes / 1_000_000) MB, \(skipped) skipped, "
                + String(format: "%.2f s, %d entries/s", seconds, rate))
    }
}
