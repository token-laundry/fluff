import Foundation
import Testing

@testable import FluffKit

@Suite struct FileContentKindTests {
    @Test func kindComesFromTheExtension() {
        let expected: [String: FileContentKind] = [
            "mov": .video, "MP4": .video, "flac": .audio, ".heic": .image, "zip": .archive, "dmg": .diskImage, "iso": .diskImage,
            "pdf": .document, "bin": .other, "": .other,
        ]
        for (name, kind) in expected {
            #expect(FileContentKind(pathExtension: name) == kind, "\(name)")
        }
        #expect(FileContentKind(url: URL(fileURLWithPath: "/Users/sample/Movies/Trip.MOV")) == .video)
    }

    @Test func noExtensionBelongsToTwoKinds() {
        var seen: [String: FileContentKind] = [:]
        for (kind, names) in FileContentKind.extensions {
            for name in names {
                #expect(seen[name] == nil, "\(name) is listed for \(kind) and \(String(describing: seen[name]))")
                #expect(name == name.lowercased())
                seen[name] = kind
            }
        }
    }
}

@Suite struct LargeFilesTests {
    private let home = FileTree.home
    private let mb = FileTree.megabyte
    private var minimum: Int64 { LargeFiles.minimumBytes }

    private func list(_ files: [(path: String, bytes: Int64, ageDays: Int?)], matched: [String] = [], minimumBytes: Int64? = nil) -> [LargeFile] {
        LargeFiles.list(
            in: FileTree.tree(files), matched: matched.map { home.appendingPathComponent($0) }, home: home, now: FileTree.now,
            minimumBytes: minimumBytes ?? minimum)
    }

    private func names(_ files: [LargeFile]) -> [String] { files.map(\.url.lastPathComponent) }

    @Test func listsFilesAtOrOverTheMinimumLargestFirst() {
        let files = list([
            ("Movies/small.mov", minimum - 1, 5),
            ("Movies/exact.mov", minimum, 400),
            ("Work/big.zip", minimum * 3, 2),
            ("Work/notes.txt", mb, 2),
        ])
        #expect(names(files) == ["big.zip", "exact.mov"])
        #expect(files[0].kind == .archive)
        #expect(files[0].bytes == minimum * 3)
        #expect(files[0].ageDays == 2)
        #expect(files[1].kind == .video)
        #expect(files[1].ageDays == 400)
        #expect(files[1].item.inode == 1)
    }

    @Test func aLowerMinimumListsMore() {
        let files = list([("a.bin", 5 * mb, 1), ("b.bin", 2 * mb, 1)], minimumBytes: 3 * mb)
        #expect(names(files) == ["a.bin"])
    }

    @Test func leavesOutRuleMatchesLibraryHiddenFoldersAndPackages() {
        let big = minimum * 2
        let files = list(
            [
                ("Movies/keep.mov", big, 1),
                ("Library/Caches/app/blob.bin", big, 1),
                (".cache/model.bin", big, 1),
                ("Work/.hidden/dump.bin", big, 1),
                ("Applications/Tool.app/Contents/Resources/data.bin", big, 1),
                ("Pictures/Photos.photoslibrary/originals/a.heic", big, 1),
                ("Work/Lib.framework/Versions/A/Lib", big, 1),
                ("Work/Plug.bundle/Contents/big.bin", big, 1),
                ("Models/weights.gguf", big, 1),
                ("Downloads/installer.dmg", big, 1),
                ("Work/Library/ok.bin", big, 1),
                ("Work/archive.app.zip", big, 1),
            ],
            matched: ["Models", "Downloads/installer.dmg"])
        #expect(Set(names(files)) == ["keep.mov", "ok.bin", "archive.app.zip"])
    }

    @Test func aTreeRootedInsideAnExcludedPlaceListsNothing() {
        let library = home.appendingPathComponent("Library/Caches")
        let tree = FileTree.tree(home: library, [("blob.bin", minimum * 2, 1)])
        #expect(LargeFiles.list(in: tree, matched: [], home: home, now: FileTree.now).isEmpty)
        let fine = FileTree.tree(home: home.appendingPathComponent("Movies"), [("a.mov", minimum * 2, 1)])
        #expect(LargeFiles.list(in: fine, matched: [], home: home, now: FileTree.now).count == 1)
    }

    @Test func packagesAreToldByExtensionOnly() {
        for name in ["Tool.app", "Photos.photoslibrary", "X.BUNDLE", "Lib.framework", "Disk.sparsebundle"] {
            #expect(FileCandidates.isPackage(name), "\(name)")
        }
        for name in ["app", ".app", "Projects", "notes.txt", "my.folder"] {
            #expect(!FileCandidates.isPackage(name), "\(name)")
        }
    }

    @Test func filtersByAgeKindAndSize() {
        let all = list([
            ("old.mov", minimum * 4, 400),
            ("new.mov", minimum * 3, 3),
            ("old.zip", minimum * 2, 90),
            ("undated.iso", minimum, nil),
        ])
        #expect(names(LargeFiles.filtered(all, by: LargeFileFilter())) == names(all))
        #expect(names(LargeFiles.filtered(all, by: LargeFileFilter(minimumAgeDays: 90))) == ["old.mov", "old.zip"])
        #expect(names(LargeFiles.filtered(all, by: LargeFileFilter(minimumAgeDays: 0))).count == 4)
        #expect(names(LargeFiles.filtered(all, by: LargeFileFilter(kinds: [.video]))) == ["old.mov", "new.mov"])
        #expect(names(LargeFiles.filtered(all, by: LargeFileFilter(kinds: [.diskImage, .archive]))) == ["old.zip", "undated.iso"])
        #expect(names(LargeFiles.filtered(all, by: LargeFileFilter(minimumBytes: minimum * 3))) == ["old.mov", "new.mov"])
        #expect(
            names(LargeFiles.filtered(all, by: LargeFileFilter(minimumBytes: minimum * 2, minimumAgeDays: 30, kinds: [.archive])))
                == ["old.zip"])
    }

    @Test func sortsBySizeAgeAndName() {
        let all = list([
            ("b.mov", minimum * 4, 3),
            ("C.mov", minimum * 3, 400),
            ("a.mov", minimum * 2, 90),
            ("d.mov", minimum, nil),
        ])
        #expect(names(LargeFiles.sorted(all, by: .size)) == ["b.mov", "C.mov", "a.mov", "d.mov"])
        #expect(names(LargeFiles.sorted(all, by: .age)) == ["C.mov", "a.mov", "b.mov", "d.mov"])
        #expect(names(LargeFiles.sorted(all, by: .name)) == ["a.mov", "b.mov", "C.mov", "d.mov"])
    }

    @Test func ageIsWholeDaysAndNeverNegative() {
        let now = FileTree.now
        #expect(LargeFiles.ageDays(since: now.addingTimeInterval(-86_399), now: now) == 0)
        #expect(LargeFiles.ageDays(since: now.addingTimeInterval(-86_400), now: now) == 1)
        #expect(LargeFiles.ageDays(since: now.addingTimeInterval(500), now: now) == 0)
    }

    @Test func matchedURLsAreTheItemsOfEveryFinding() {
        let item = Item(url: home.appendingPathComponent("Models"), bytes: 1, inode: 1, modified: nil)
        let finding = Finding(rule: CLIRules.review, items: [item], bytes: 1, lastUsed: nil, preselected: false)
        #expect([finding].matchedURLs == [item.url])
    }
}
