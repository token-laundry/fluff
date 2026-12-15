import Foundation
import Testing

@testable import FluffKit

@Suite struct CLIFilesParserTests {
    @Test func parsesTheOptions() throws {
        #expect(try CLIParser.parse(["large-files"]) == .largeFiles(CLIFilesOptions()))
        #expect(
            try CLIParser.parse(["large-files", "--min-size", "2GB", "--min-age=90", "--json"])
                == .largeFiles(CLIFilesOptions(minimumBytes: 2_000_000_000, minimumAgeDays: 90, json: true)))
        #expect(try CLIParser.parse(["duplicates", "--min-size=5MB"]) == .duplicates(CLIFilesOptions(minimumBytes: 5_000_000)))
        #expect(try CLIParser.parse(["duplicates", "--json"]) == .duplicates(CLIFilesOptions(json: true)))
        #expect(try CLIParser.parse(["duplicates", "--help"]) == .help)
    }

    @Test func refusesWhatItDoesNotUnderstand() {
        let bad: [[String]] = [
            ["large-files", "--min-size"], ["large-files", "--min-size", "huge"], ["large-files", "--min-size="],
            ["large-files", "--min-size", "10"], ["large-files", "--min-age", "soon"], ["large-files", "--min-age", "-3"],
            ["large-files", "--yes"], ["large-files", "extra"], ["duplicates", "--min-age", "3"], ["duplicates", "--min-size", "1kB"],
            ["duplicates", "--yes"],
        ]
        for arguments in bad {
            #expect(throws: CLIUsageError.self, "\(arguments)") { try CLIParser.parse(arguments) }
        }
    }

    @Test func helpTakesItsSizesFromTheConstants() {
        #expect(CLIParser.usage.contains("fluff large-files [--min-size <size>] [--min-age <days>] [--json]"))
        #expect(CLIParser.usage.contains("fluff duplicates [--min-size <size>] [--json]"))
        #expect(CLIParser.usage.contains("(default \(ByteFormat.string(LargeFiles.minimumBytes)))"))
        #expect(CLIParser.usage.contains("(default \(ByteFormat.string(DuplicateFinder.minimumBytes)))"))
        let other = CLIParser.usage(largeMinimum: 7_000_000_000, duplicateMinimum: 3_000_000)
        #expect(other.contains("(default 7.0 GB)"))
        #expect(other.contains("(default 3.0 MB)"))
    }
}

@Suite struct CLIFilesCommandTests {
    private let minimum = LargeFiles.minimumBytes

    /// A fixture whose scan returns a tree over real files in the fake home. Sizes in the
    /// tree are made up, the files themselves are tiny.
    private func fixture(_ files: [(path: String, bytes: Int64, ageDays: Int?)], data: [String: Data] = [:]) throws -> CLIFixture {
        let f = try CLIFixture()
        for file in files {
            let path = f.files.home.h(file.path)
            try f.files.home.dir((path as NSString).deletingLastPathComponent)
            try (data[file.path] ?? Data("x".utf8)).write(to: URL(fileURLWithPath: path))
        }
        f.now = FileTree.now
        let home = f.files.home
        f.tree = FileTree.tree(home: f.homeURL, files) { home.inode($0.path) ?? 0 }
        return f
    }

    @Test func largeFilesText() async throws {
        let f = try fixture([
            ("Movies/old.mov", minimum * 20, 400),
            ("Documents/backup.zip", minimum * 3, 12),
            ("Models/weights.bin", minimum * 50, 1),
            ("Library/Caches/blob.bin", minimum * 9, 1),
            ("Work/small.bin", minimum - 1, 1),
        ])
        f.findings = [
            Finding(
                rule: CLIRules.review,
                items: [Item(url: f.homeURL.appendingPathComponent("Models"), bytes: minimum * 50, inode: 1, modified: nil)],
                bytes: minimum * 50, lastUsed: nil, preselected: false)
        ]
        let (code, capture) = await f.run("large-files")
        #expect(code == 0)
        #expect(capture.err.isEmpty)
        #expect(f.scans.calls == [true], "one full scan")
        #expect(f.executions.calls.isEmpty)
        let out = capture.out
        #expect(out.contains("Your files of \(ByteFormat.string(minimum)) and more that no rule covers (full scan):"))
        #expect(out.contains("\(ByteFormat.string(minimum * 20))  400 days  video    ~/Movies/old.mov"))
        #expect(out.contains("12 days  archive  ~/Documents/backup.zip  view only"))
        #expect(out.contains("2 files, \(ByteFormat.string(minimum * 23)). Nothing here is recommended for removal."))
        #expect(out.contains("View only:"))
        for hidden in ["weights.bin", "blob.bin", "small.bin", f.homeURL.path] {
            #expect(!out.contains(hidden), "\(hidden)")
        }
    }

    @Test func largeFilesOptionsNarrowTheList() async throws {
        let f = try fixture([("Movies/old.mov", minimum * 20, 400), ("Movies/new.mov", minimum * 2, 3), ("Movies/mid.mov", minimum / 2, 500)])
        let (_, aged) = await f.run("large-files", "--min-age", "30")
        #expect(aged.out.contains("old.mov"))
        #expect(!aged.out.contains("new.mov"))
        #expect(aged.out.contains("not modified for 30 days or longer"))
        #expect(!aged.out.contains("View only:"))

        let (_, lower) = await f.run("large-files", "--min-size", "\(minimum / 2)")
        #expect(lower.out.contains("mid.mov"))
        #expect(lower.out.contains("Your files of \(ByteFormat.string(minimum / 2)) and more"))

        let (code, none) = await f.run("large-files", "--min-size", "\(minimum * 100)")
        #expect(code == 0)
        #expect(none.out == "No files of \(ByteFormat.string(minimum * 100)) and more that no rule covers (full scan).")
    }

    @Test func largeFilesJSON() async throws {
        let f = try fixture([("Movies/old.mov", minimum * 20, 400), ("Desktop/disk.dmg", minimum * 2, nil)])
        let (code, capture) = await f.run("large-files", "--json")
        #expect(code == 0)
        let json = try capture.json()
        #expect(Set(json.keys) == ["schemaVersion", "minimumBytes", "minimumAgeDays", "totalBytes", "files"])
        #expect(json["schemaVersion"] as? Int == 1)
        #expect(json["minimumBytes"] as? Int64 == minimum)
        #expect(json["minimumAgeDays"] is NSNull)
        #expect(json["totalBytes"] as? Int64 == minimum * 22)
        let files = try #require(json["files"] as? [[String: Any]])
        #expect(files.count == 2)
        #expect(Set(files[0].keys) == ["path", "bytes", "modified", "ageDays", "kind", "viewOnly", "viewOnlyReason"])
        #expect(files[0]["path"] as? String == f.files.home.h("Movies/old.mov"))
        #expect(files[0]["bytes"] as? Int64 == minimum * 20)
        #expect(files[0]["ageDays"] as? Int == 400)
        #expect(files[0]["kind"] as? String == "video")
        #expect(files[0]["viewOnly"] as? Bool == false)
        #expect(files[0]["viewOnlyReason"] is NSNull)
        #expect((files[0]["modified"] as? String)?.hasSuffix("Z") == true)
        #expect(files[1]["kind"] as? String == "diskImage")
        #expect(files[1]["modified"] is NSNull)
        #expect(files[1]["ageDays"] is NSNull)
        #expect(files[1]["viewOnly"] as? Bool == true)
        #expect(files[1]["viewOnlyReason"] as? String == "denylisted")
    }

    @Test func aScanWithoutATreeIsAnError() async throws {
        let f = try CLIFixture()
        for command in ["large-files", "duplicates"] {
            let (code, capture) = await f.run(command)
            #expect(code == 1)
            #expect(capture.out.isEmpty)
            #expect(capture.err.contains("no file tree"))
        }
    }

    private func duplicatesFixture() throws -> CLIFixture {
        let size = Int(DuplicateFinder.minimumBytes) + 10
        let same = DuplicateFiles.content(size, fill: 3)
        let allocated = DuplicateFinder.minimumBytes * 2
        return try fixture(
            [
                ("Movies/clip.mov", allocated, 1),
                ("Documents/clip copy.mov", allocated, 1),
                ("Work/other.mov", allocated, 1),
                ("Work/gone.mov", allocated, 1),
                ("Library/Caches/clip.mov", allocated, 1),
            ],
            data: [
                "Movies/clip.mov": same, "Documents/clip copy.mov": same, "Library/Caches/clip.mov": same,
                "Work/other.mov": DuplicateFiles.content(size, fill: 4),
            ])
    }

    @Test func duplicatesText() async throws {
        let f = try duplicatesFixture()
        try FileManager.default.moveItem(atPath: f.files.home.h("Work/gone.mov"), toPath: f.files.home.h("Work/moved.mov"))
        let (code, capture) = await f.run("duplicates")
        #expect(code == 0)
        #expect(capture.err.isEmpty)
        #expect(f.scans.calls == [true])
        #expect(f.executions.calls.isEmpty)
        let out = capture.out
        let size = ByteFormat.string(DuplicateFinder.minimumBytes + 10)
        #expect(out.contains("Duplicates among your files of \(ByteFormat.string(DuplicateFinder.minimumBytes)) and more (full scan):"))
        #expect(out.contains("2 copies, \(size) each, up to "))
        #expect(out.contains("~/Documents/clip copy.mov  view only"))
        #expect(out.contains("~/Movies/clip.mov"))
        #expect(out.contains("1 group, up to "))
        #expect(out.contains("upper bound"))
        #expect(out.contains("Nothing was changed"))
        #expect(out.contains("1 file could not be compared and was left out."))
        #expect(!out.contains("other.mov"))
        #expect(!out.contains("Library"))
        // Every file is still where it was.
        for path in ["Movies/clip.mov", "Documents/clip copy.mov", "Work/other.mov", "Work/moved.mov", "Library/Caches/clip.mov"] {
            #expect(FileManager.default.fileExists(atPath: f.files.home.h(path)), "\(path)")
        }
    }

    @Test func duplicatesJSON() async throws {
        let f = try duplicatesFixture()
        try FileManager.default.moveItem(atPath: f.files.home.h("Work/gone.mov"), toPath: f.files.home.h("Work/moved.mov"))
        let (code, capture) = await f.run("duplicates", "--json")
        #expect(code == 0)
        let json = try capture.json()
        #expect(
            Set(json.keys) == ["schemaVersion", "minimumBytes", "reclaimableBytes", "reclaimableIsUpperBound", "groups", "skipped"])
        #expect(json["minimumBytes"] as? Int64 == DuplicateFinder.minimumBytes)
        #expect(json["reclaimableIsUpperBound"] as? Bool == true)
        let groups = try #require(json["groups"] as? [[String: Any]])
        let group = try #require(groups.first)
        #expect(groups.count == 1)
        #expect(Set(group.keys) == ["sha256", "logicalBytes", "reclaimableBytes", "copies"])
        #expect((group["sha256"] as? String)?.count == 64)
        #expect(group["logicalBytes"] as? Int64 == DuplicateFinder.minimumBytes + 10)
        #expect(json["reclaimableBytes"] as? Int64 == group["reclaimableBytes"] as? Int64)
        let copies = try #require(group["copies"] as? [[String: Any]])
        #expect(copies.map { $0["path"] as? String } == [f.files.home.h("Documents/clip copy.mov"), f.files.home.h("Movies/clip.mov")])
        #expect(Set(copies[0].keys) == ["path", "allocatedBytes", "logicalBytes", "inode", "modified", "viewOnly", "viewOnlyReason"])
        #expect(copies[0]["viewOnly"] as? Bool == true)
        #expect(copies[0]["viewOnlyReason"] as? String == "denylisted")
        #expect(copies[1]["viewOnly"] as? Bool == false)
        #expect(copies[1]["viewOnlyReason"] is NSNull)
        #expect(copies[1]["inode"] as? UInt64 == f.files.home.inode(f.files.home.h("Movies/clip.mov")))
        #expect(copies[1]["logicalBytes"] as? Int64 == DuplicateFinder.minimumBytes + 10)
        let skipped = try #require(json["skipped"] as? [[String: Any]])
        #expect(skipped.count == 1)
        #expect(skipped[0]["path"] as? String == f.files.home.h("Work/gone.mov"))
        #expect(skipped[0]["reason"] as? String == "unreadable")
    }

    @Test func duplicatesWithNothingFound() async throws {
        let f = try fixture([("Movies/one.mov", DuplicateFinder.minimumBytes * 2, 1)])
        let (code, capture) = await f.run("duplicates", "--min-size", "5MB")
        #expect(code == 0)
        #expect(capture.out == "No duplicates among your files of 5.0 MB and more (full scan).")
    }
}
