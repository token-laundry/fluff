import Foundation
import Testing

@testable import FluffKit

/// Counts what the view model asks of the disk, and on which thread.
private final class FilesProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var refusalCalls = 0
    private var searchCalls = 0
    private var mainThreadCalls = 0

    var refusals: Int { lock.withLock { refusalCalls } }
    var searches: Int { lock.withLock { searchCalls } }
    var onMainThread: Int { lock.withLock { mainThreadCalls } }

    func refusal() { lock.withLock { refusalCalls += 1; if Thread.isMainThread { mainThreadCalls += 1 } } }
    func search() { lock.withLock { searchCalls += 1; if Thread.isMainThread { mainThreadCalls += 1 } } }
    func unchanged() { lock.withLock { if Thread.isMainThread { mainThreadCalls += 1 } } }
}

/// A temporary home with real files, a scan tree that lists them, and a view model on the
/// real guard and the real duplicate finder. Nothing here leaves the temporary directory, and
/// the cleaner only records plans.
@MainActor
private final class FilesFixture {
    static let megabyte: Int64 = 1_000_000

    let files: DuplicateFiles
    let cleaner = CleanUpRecordingCleaner()
    let probe = FilesProbe()
    let cleanUp: CleanUpViewModel
    let model: FilesViewModel
    private var listed: [(path: String, bytes: Int64, ageDays: Int?)] = []

    init(removalEnabled: Bool = true, git: FakeGit? = nil, search: FilesServices.Search? = nil) throws {
        let files = try DuplicateFiles()
        self.files = files
        let home = files.homeURL
        let safetyGuard = git.map { files.home.makeGuard(git: $0) } ?? files.home.makeGuard()
        let finder = DuplicateFinder(minimumBytes: 1)
        let probe = probe
        cleanUp = CleanUpViewModel(cleaner: cleaner, planBuilder: CleanUpFixtures.builder, home: home, ignoreRule: { _ in })
        let services = FilesServices(
            refusal: { item in
                probe.refusal()
                return ManualTrash.refusal(for: item, home: home, safetyGuard: safetyGuard)
            },
            findDuplicates: { candidates, progress in
                probe.search()
                if let search { return try await search(candidates, progress) }
                return try await finder.find(candidates, progress: progress)
            },
            isUnchanged: { copy in
                probe.unchanged()
                return finder.isUnchanged(copy)
            }
        )
        model = FilesViewModel(cleanUp: cleanUp, services: services, home: home, removalEnabled: removalEnabled)
        model.now = { FileTree.now }
    }

    /// Writes a file and lists it in the next tree with a made up allocated size.
    @discardableResult
    func add(_ relative: String, megabytes: Int64 = 200, ageDays: Int? = 10, content: Data = Data([1])) throws -> URL {
        listed.append((relative, megabytes * Self.megabyte, ageDays))
        return try files.write(relative, content)
    }

    func scan(matched: [URL] = []) {
        let home = files.home
        let tree = FileTree.tree(home: files.homeURL, listed) { home.inode($0.path) ?? 0 }
        model.setScan(tree: tree, matched: matched)
    }

    func url(_ relative: String) -> URL { URL(fileURLWithPath: files.home.h(relative)) }
    func id(_ relative: String) -> String { url(relative).path }

    func group(holding relative: String) throws -> DuplicateGroup {
        try #require(model.duplicateGroups.first { $0.copies.contains { $0.id == id(relative) } })
    }

    func copy(_ relative: String) throws -> DuplicateCopy {
        try #require(try group(holding: relative).copies.first { $0.id == id(relative) })
    }

    func search() async {
        model.startDuplicateSearch()
        await model.waitForDuplicateSearch()
        await model.waitForChecks()
    }
}

@MainActor
@Suite struct FilesLargeListTests {
    @Test func listsFiltersAndSortsTheLastScan() async throws {
        let f = try FilesFixture()
        try f.add("Movies/big.mov", megabytes: 900, ageDays: 400)
        try f.add("Movies/alpha.mov", megabytes: 300, ageDays: 20)
        try f.add("Downloads/Tool.dmg", megabytes: 600, ageDays: 800)
        try f.add("Downloads/small.zip", megabytes: 50, ageDays: 900)
        try f.add("Library/Caches/huge.bin", megabytes: 5_000, ageDays: 1)
        #expect(!f.model.hasScan)
        f.scan()

        #expect(f.model.hasScan)
        #expect(f.model.visibleLargeFiles.map(\.url.lastPathComponent) == ["big.mov", "Tool.dmg", "alpha.mov"])
        #expect(f.model.availableKinds == [.video, .diskImage])
        #expect(f.model.visibleLargeBytes == 1_800 * FilesFixture.megabyte)

        f.model.sort = .age
        #expect(f.model.visibleLargeFiles.map(\.url.lastPathComponent) == ["Tool.dmg", "big.mov", "alpha.mov"])
        f.model.sort = .name
        #expect(f.model.visibleLargeFiles.map(\.url.lastPathComponent) == ["alpha.mov", "big.mov", "Tool.dmg"])

        f.model.kindFilter = .video
        #expect(f.model.visibleLargeFiles.map(\.url.lastPathComponent) == ["alpha.mov", "big.mov"])
        f.model.ageFilter = .year
        #expect(f.model.visibleLargeFiles.map(\.url.lastPathComponent) == ["big.mov"])
        f.model.kindFilter = nil
        f.model.ageFilter = .twoYears
        #expect(f.model.visibleLargeFiles.map(\.url.lastPathComponent) == ["Tool.dmg"])
        f.model.ageFilter = .any
        f.model.sizeFilter = .fiveTimes
        #expect(f.model.visibleLargeFiles.map(\.url.lastPathComponent) == ["big.mov", "Tool.dmg"])
    }

    @Test func filterTitlesAreComputedFromTheKitMinimum() {
        #expect(FilesSizeFilter.base.minimumBytes == LargeFiles.minimumBytes)
        for filter in FilesSizeFilter.allCases {
            #expect(filter.title == "At least \(ByteFormat.string(LargeFiles.minimumBytes * filter.rawValue))")
        }
        #expect(FilesAgeFilter.any.minimumDays == nil)
        #expect(FilesAgeFilter.allCases.compactMap(\.minimumDays) == [30, 182, 365, 730])
    }

    @Test func aRowTheFilterHidesIsNeverActedOn() async throws {
        let f = try FilesFixture()
        try f.add("Movies/big.mov", megabytes: 900)
        try f.add("Downloads/Tool.dmg", megabytes: 600)
        f.scan()
        await f.model.waitForChecks()
        f.model.largeSelection = [f.id("Movies/big.mov"), f.id("Downloads/Tool.dmg")]
        #expect(f.model.selectedLargeFiles.count == 2)

        f.model.kindFilter = .diskImage
        #expect(f.model.selectedLargeFiles.map(\.url.lastPathComponent) == ["Tool.dmg"])
        f.model.reviewLargeTrash()
        #expect(f.cleanUp.confirmation?.rows.map(\.target) == ["~/Downloads/Tool.dmg"])
    }

    @Test func theGuardIsAskedOffTheMainThreadAndMarksViewOnlyFiles() async throws {
        let f = try FilesFixture(git: FakeGit(.success(true)))
        try f.add("Movies/big.mov")
        try f.add("Documents/report.pdf")
        try f.files.home.dir(f.files.home.h("work/repo/.git"))
        try f.add("work/repo/data.bin")
        f.scan()

        #expect(f.model.trashability(for: f.id("Movies/big.mov")) == .checking)
        #expect(f.model.unavailableReason(for: f.id("Movies/big.mov")) == FilesText.checking)
        #expect(f.model.isChecking)
        await f.model.waitForChecks()

        #expect(!f.model.isChecking)
        #expect(f.probe.refusals == 3)
        #expect(f.probe.onMainThread == 0)
        #expect(f.model.trashability(for: f.id("Movies/big.mov")) == .allowed)
        #expect(f.model.trashability(for: f.id("Documents/report.pdf")) == .viewOnly(.denylisted))
        #expect(f.model.trashability(for: f.id("work/repo/data.bin")) == .viewOnly(.containsGitTrackedFiles))
        #expect(f.model.unavailableReason(for: f.id("Documents/report.pdf")) == FilesText.viewOnly(.denylisted))
        for reason in RefusalReason.allCases {
            #expect(FilesText.viewOnly(reason).hasPrefix("View only"))
        }
    }

    @Test func manyFilesAreAskedAboutInBatches() async throws {
        let f = try FilesFixture()
        let count = FilesViewModel.checkBatch * 2 + 3
        for index in 0..<count { try f.add("Movies/clip-\(index).mov") }
        f.scan()
        await f.model.waitForChecks()
        #expect(f.probe.refusals == count)
        #expect(f.model.largeFiles.allSatisfy { f.model.trashability(for: $0.id) == .allowed })
    }

    @Test func moveToTrashPlansOnlyWhatTheGuardAllowsInOnePlan() async throws {
        let f = try FilesFixture()
        try f.add("Movies/big.mov", megabytes: 900)
        try f.add("Movies/other.mov", megabytes: 300)
        try f.add("Documents/report.pdf", megabytes: 200)
        f.scan()
        #expect(f.model.largeTrashUnavailableReason == "Select a file first.")

        f.model.largeSelection = [f.id("Movies/big.mov")]
        #expect(f.model.largeTrashUnavailableReason == FilesText.checking)
        f.model.reviewLargeTrash()
        #expect(f.cleanUp.phase == .choosing, "an unchecked file is never planned")
        await f.model.waitForChecks()

        f.model.largeSelection = [f.id("Documents/report.pdf")]
        #expect(f.model.largeTrashUnavailableReason == FilesText.viewOnly(.denylisted))
        f.model.reviewLargeTrash()
        #expect(f.cleanUp.phase == .choosing)

        f.model.largeSelection = Set(f.model.largeFiles.map(\.id))
        #expect(f.model.largeTrashCandidates.map(\.url.lastPathComponent) == ["big.mov", "other.mov"])
        #expect(f.model.largeTrashUnavailableReason == nil)
        f.model.reviewLargeTrash()

        let sheet = try #require(f.cleanUp.confirmation)
        #expect(f.cleanUp.phase == .confirming)
        #expect(sheet.rows.map(\.target) == ["~/Movies/big.mov", "~/Movies/other.mov"])
        #expect(sheet.plan.actions.allSatisfy { $0.method == .trash && $0.ruleID == ManualTrash.ruleID })
        #expect(f.cleaner.plans.isEmpty, "opening the sheet runs nothing")
        #expect(f.model.largeTrashUnavailableReason != nil, "no second plan while the sheet is up")

        f.cleanUp.confirm()
        await f.cleanUp.waitForRun()
        #expect(f.cleaner.plans == [sheet.plan])
        f.model.runFinished(try #require(f.cleanUp.outcome))
        #expect(f.model.largeFiles.map(\.url.lastPathComponent) == ["report.pdf"])
        #expect(f.model.largeSelection == [f.id("Documents/report.pdf")])
        #expect(FileManager.default.fileExists(atPath: f.url("Movies/big.mov").path), "the recording cleaner moves nothing")
    }

    @Test func nothingCanBeRemovedOnSampleDataOrFromAnOldScan() async throws {
        let sample = try FilesFixture(removalEnabled: false)
        try sample.add("Movies/big.mov")
        sample.scan()
        await sample.model.waitForChecks()
        sample.model.largeSelection = [sample.id("Movies/big.mov")]
        #expect(sample.model.largeTrashUnavailableReason == FilesText.sampleData)
        sample.model.reviewLargeTrash()
        #expect(sample.cleanUp.phase == .choosing)

        let old = try FilesFixture()
        try old.add("Movies/big.mov")
        old.scan()
        await old.model.waitForChecks()
        old.model.largeSelection = [old.id("Movies/big.mov")]
        old.cleanUp.scannedAt = Date(timeIntervalSinceNow: -2 * CleanUpViewModel.maxScanAge)
        #expect(old.model.largeTrashUnavailableReason == "This scan is more than a day old. Scan again first.")
        old.model.reviewLargeTrash()
        #expect(old.cleanUp.phase == .choosing)
    }

    @Test func aNewScanAsksTheGuardAgain() async throws {
        let f = try FilesFixture()
        try f.add("Movies/big.mov")
        f.scan()
        await f.model.waitForChecks()
        f.model.largeSelection = [f.id("Movies/big.mov"), "/gone"]
        f.scan()
        #expect(f.model.trashability(for: f.id("Movies/big.mov")) == .checking)
        #expect(f.model.largeSelection == [f.id("Movies/big.mov")])
        await f.model.waitForChecks()
        #expect(f.model.trashability(for: f.id("Movies/big.mov")) == .allowed)
        #expect(f.probe.refusals == 2)
    }
}

@MainActor
@Suite struct FilesDuplicateTests {
    typealias D = DuplicateFiles

    /// Two groups: three copies of a film (one in Documents) and two of an archive.
    private func fixture(removalEnabled: Bool = true) async throws -> FilesFixture {
        let f = try FilesFixture(removalEnabled: removalEnabled)
        let film = D.content(4_000, fill: 3)
        let archive = D.content(2_000, fill: 5)
        let day: TimeInterval = 86_400
        try f.files.setModified(try f.add("Movies/film.mov", content: film), FileTree.now.addingTimeInterval(-30 * day))
        try f.files.setModified(try f.add("Movies/copy/film.mov", content: film), FileTree.now.addingTimeInterval(-10 * day))
        try f.files.setModified(try f.add("Documents/film.mov", content: film), FileTree.now.addingTimeInterval(-90 * day))
        try f.files.setModified(try f.add("Downloads/a.zip", content: archive), FileTree.now.addingTimeInterval(-5 * day))
        try f.files.setModified(try f.add("Downloads/b.zip", content: archive), FileTree.now.addingTimeInterval(-6 * day))
        try f.add("Movies/single.mov", content: D.content(3_000, fill: 9))
        f.scan()
        await f.model.waitForChecks()
        return f
    }

    @Test func theSearchRunsOnlyWhenAskedAndOffTheMainThread() async throws {
        let f = try await fixture()
        #expect(f.model.duplicateState == .idle)
        #expect(f.probe.searches == 0, "a scan alone reads no file contents")
        #expect(f.model.searchUnavailableReason == nil)

        await f.search()
        #expect(f.probe.searches == 1)
        #expect(f.probe.onMainThread == 0)
        #expect(f.model.duplicateState == .finished)
        #expect(f.model.duplicateGroups.map(\.copies.count) == [3, 2])
        #expect(f.model.duplicateGroups.map(\.reclaimableBytes) == f.model.duplicateGroups.map(\.reclaimableBytes).sorted(by: >))
        #expect(f.model.duplicateReclaimableBytes == f.model.duplicateGroups.reduce(0) { $0 + $1.reclaimableBytes })
        #expect(f.model.ticked.isEmpty, "nothing is ticked for the user")
        #expect(f.model.tickedBytes == 0)
        #expect(f.model.trashability(for: f.id("Documents/film.mov")) == .viewOnly(.denylisted))
        #expect(f.model.trashability(for: f.id("Movies/film.mov")) == .allowed)
    }

    @Test func aSearchNeedsAScan() throws {
        let f = try FilesFixture()
        #expect(f.model.searchUnavailableReason != nil)
        f.model.startDuplicateSearch()
        #expect(f.model.duplicateState == .idle)
        #expect(f.probe.searches == 0)
    }

    @Test func progressIsShownAndCancelStopsTheSearch() async throws {
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let f = try FilesFixture(search: { _, progress in
            progress(DuplicateProgress(filesHashed: 1, bytesHashed: 10, totalFiles: 4, totalBytes: 40))
            startedContinuation.yield()
            try await Task.sleep(for: .seconds(60))
            return DuplicateScanResult(groups: [], skipped: [])
        })
        try f.add("Movies/film.mov")
        f.scan()

        f.model.startDuplicateSearch()
        #expect(f.model.duplicateState == .searching(nil))
        #expect(f.model.searchUnavailableReason == "A search is running.")
        for await _ in started { break }
        for _ in 0..<200 where f.model.duplicateState == .searching(nil) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(f.model.duplicateState == .searching(DuplicateProgress(filesHashed: 1, bytesHashed: 10, totalFiles: 4, totalBytes: 40)))

        let task = f.model.searchTask
        f.model.cancelDuplicateSearch()
        #expect(f.model.duplicateState == .idle)
        await task?.value
        #expect(f.model.duplicateState == .idle)
        #expect(f.model.duplicateGroups.isEmpty)
    }

    @Test func aFailedSearchSaysSo() async throws {
        let f = try FilesFixture(search: { _, _ in throw DuplicateReadError(code: EIO) })
        try f.add("Movies/film.mov")
        f.scan()
        await f.search()
        guard case .failed = f.model.duplicateState else {
            Issue.record("expected a failed search, got \(f.model.duplicateState)")
            return
        }
    }

    @Test func theProgressGateLetsTheLastReportThrough() {
        let gate = DuplicateProgressGate(interval: .seconds(60))
        let part = DuplicateProgress(filesHashed: 1, bytesHashed: 1, totalFiles: 3, totalBytes: 3)
        #expect(gate.passes(part))
        #expect(!gate.passes(part))
        #expect(gate.passes(DuplicateProgress(filesHashed: 3, bytesHashed: 3, totalFiles: 3, totalBytes: 3)))
    }

    @Test func theLastUntickedCopyCannotBeTicked() async throws {
        let f = try await fixture()
        await f.search()
        let group = try f.group(holding: "Downloads/a.zip")
        let a = try f.copy("Downloads/a.zip")
        let b = try f.copy("Downloads/b.zip")

        #expect(f.model.canTick(a, in: group))
        f.model.setTicked(a, in: group, true)
        #expect(f.model.isTicked(a))
        #expect(f.model.tickedCount(in: group) == 1)
        #expect(f.model.tickedBytes == a.allocatedBytes)

        #expect(!f.model.canTick(b, in: group))
        #expect(f.model.tickBlockedReason(b, in: group) == FilesText.lastCopy)
        f.model.setTicked(b, in: group, true)
        #expect(!f.model.isTicked(b), "the model refuses, whatever the screen allows")

        #expect(f.model.tickBlockedReason(a, in: group) == nil, "a ticked copy can always be unticked")
        f.model.setTicked(a, in: group, false)
        #expect(f.model.canTick(b, in: group))
        f.model.setTicked(b, in: group, true)
        f.model.clearTicks()
        #expect(f.model.ticked.isEmpty)
    }

    @Test func aViewOnlyCopyCannotBeTickedAndCountsAsTheCopyThatStays() async throws {
        let f = try await fixture()
        await f.search()
        let group = try f.group(holding: "Movies/film.mov")
        let protected = try f.copy("Documents/film.mov")

        #expect(f.model.tickBlockedReason(protected, in: group) == FilesText.viewOnly(.denylisted))
        f.model.setTicked(protected, in: group, true)
        #expect(!f.model.isTicked(protected))

        f.model.setTicked(try f.copy("Movies/film.mov"), in: group, true)
        f.model.setTicked(try f.copy("Movies/copy/film.mov"), in: group, true)
        #expect(f.model.tickedCount(in: group) == 2, "the view only copy stays, so both others may go")
    }

    @Test func keepNewestAndKeepOldestTickTheOthers() async throws {
        let f = try await fixture()
        await f.search()
        let films = try f.group(holding: "Movies/film.mov")
        let archives = try f.group(holding: "Downloads/a.zip")
        #expect(f.model.keepUnavailableReason == nil)

        f.model.keep(.keepNewest, in: films)
        #expect(f.model.ticked == [f.id("Movies/film.mov")], "newest stays, the view only copy is never ticked")
        f.model.keep(.keepOldest, in: films)
        #expect(f.model.ticked == [f.id("Movies/film.mov"), f.id("Movies/copy/film.mov")])

        f.model.keepAll(.keepNewest)
        #expect(f.model.ticked == [f.id("Movies/film.mov"), f.id("Downloads/b.zip")])
        f.model.keepAll(.keepOldest)
        #expect(f.model.ticked == [f.id("Movies/film.mov"), f.id("Movies/copy/film.mov"), f.id("Downloads/a.zip")])
        #expect(f.model.tickedCount(in: archives) == 1)
        #expect(f.model.tickedBytes == f.model.tickedCopies.reduce(0) { $0 + $1.allocatedBytes })
        try DuplicateSelection.validate(f.model.tickedCopies.map(\.url), in: f.model.duplicateGroups)
    }

    @Test func reviewComparesWithTheDiskAndOpensOnePlan() async throws {
        let f = try await fixture()
        await f.search()
        f.model.keepAll(.keepNewest)
        #expect(f.model.duplicateTrashUnavailableReason == nil)

        await f.model.reviewDuplicateTrash()
        #expect(f.probe.onMainThread == 0, "the files are compared off the main thread")
        #expect(f.model.duplicateNotice == nil)
        let sheet = try #require(f.cleanUp.confirmation)
        #expect(Set(sheet.rows.map(\.target)) == ["~/Movies/film.mov", "~/Downloads/b.zip"])
        #expect(sheet.plan.actions.allSatisfy { $0.method == .trash && $0.ruleID == ManualTrash.ruleID })
        #expect(f.cleaner.plans.isEmpty)

        // Ticks are frozen while the sheet is up.
        let archives = try f.group(holding: "Downloads/a.zip")
        f.model.setTicked(try f.copy("Downloads/b.zip"), in: archives, false)
        #expect(f.model.ticked.contains(f.id("Downloads/b.zip")))

        f.cleanUp.confirm()
        await f.cleanUp.waitForRun()
        f.model.runFinished(try #require(f.cleanUp.outcome))
        #expect(f.model.ticked.isEmpty)
        #expect(f.model.duplicateGroups.map { $0.copies.map(\.url.lastPathComponent) } == [["film.mov", "film.mov"]])
        #expect(!f.model.largeFiles.contains { $0.id == f.id("Movies/film.mov") })
    }

    @Test func aTickedCopyThatChangedIsDroppedAndNothingIsPlanned() async throws {
        let f = try await fixture()
        await f.search()
        f.model.keepAll(.keepNewest)
        try D.content(4_000, fill: 4).write(to: f.url("Movies/film.mov"))

        await f.model.reviewDuplicateTrash()
        #expect(f.cleanUp.phase == .choosing)
        #expect(f.model.duplicateNotice == FilesText.changedNotice(1))
        #expect(!f.model.ticked.contains(f.id("Movies/film.mov")))
        #expect(f.model.ticked == [f.id("Downloads/b.zip")])
        let films = try f.group(holding: "Movies/copy/film.mov")
        #expect(films.copies.count == 2)
        #expect(f.model.largeFiles.contains { $0.id == f.id("Movies/film.mov") }, "the file is still on disk and still listed as large")

        await f.model.reviewDuplicateTrash()
        #expect(f.cleanUp.confirmation?.rows.map(\.target) == ["~/Downloads/b.zip"])
        #expect(f.model.duplicateNotice == nil)
    }

    @Test func whenTheCopyThatStaysChangedTheGroupLosesItsTicks() async throws {
        let f = try await fixture()
        await f.search()
        let archives = try f.group(holding: "Downloads/a.zip")
        f.model.keep(.keepNewest, in: archives)
        #expect(f.model.ticked == [f.id("Downloads/b.zip")])
        try D.content(2_000, fill: 6).write(to: f.url("Downloads/a.zip"))

        await f.model.reviewDuplicateTrash()
        #expect(f.cleanUp.phase == .choosing)
        #expect(f.model.ticked.isEmpty, "b.zip may be the last copy of that content now")
        #expect(f.model.duplicateGroups.count == 1)
        #expect(f.model.duplicateNotice == FilesText.changedNotice(1))
        f.model.dismissDuplicateNotice()
        #expect(f.model.duplicateNotice == nil)
    }

    @Test func aSelectionOfEveryCopyIsRefusedBeforeAnyPlan() async throws {
        let f = try await fixture()
        await f.search()
        let archives = try f.group(holding: "Downloads/a.zip")
        // What the screen and `setTicked` never allow.
        f.model.ticked = Set(archives.copies.map(\.id))

        await f.model.reviewDuplicateTrash()
        #expect(f.cleanUp.phase == .choosing)
        #expect(f.model.ticked.isEmpty)
        #expect(f.model.duplicateNotice != nil)
    }

    @Test func duplicatesAreNeverRemovedOnSampleData() async throws {
        let f = try await fixture(removalEnabled: false)
        await f.search()
        f.model.keepAll(.keepNewest)
        #expect(!f.model.ticked.isEmpty)
        #expect(f.model.duplicateTrashUnavailableReason == FilesText.sampleData)
        await f.model.reviewDuplicateTrash()
        #expect(f.cleanUp.phase == .choosing)
    }

    @Test func aNewSearchStartsWithoutTicksAndANewScanKeepsTheResult() async throws {
        let f = try await fixture()
        await f.search()
        f.model.keepAll(.keepOldest)
        f.scan()
        #expect(f.model.duplicateGroups.count == 2)
        #expect(f.model.keepUnavailableReason != nil, "helpers wait for the guard")
        await f.model.waitForChecks()
        #expect(f.model.trashability(for: f.id("Documents/film.mov")) == .viewOnly(.denylisted))

        await f.search()
        #expect(f.model.ticked.isEmpty)
        #expect(f.model.duplicateGroups.count == 2)
    }
}

@MainActor
@Suite struct ManualTrashSeveralItemsTests {
    typealias F = CleanUpFixtures

    private func item(_ relative: String, inode: UInt64? = 9, bytes: Int64 = 4_000) -> Item {
        Item(url: F.home.appendingPathComponent(relative), bytes: bytes, inode: inode, modified: nil)
    }

    @Test func oneFindingCoversExactlyThePickedPaths() throws {
        let finding = try #require(
            ManualTrash.finding(for: [item("Movies/a.mov"), item("Downloads/b.zip", bytes: 1_000), item("Movies/a.mov")], home: F.home))
        #expect(finding.rule.detect.paths == ["~/Movies/a.mov", "~/Downloads/b.zip"])
        #expect(finding.rule.remove == Removal(kind: .trash))
        #expect(finding.items.count == 2)
        #expect(finding.bytes == 5_000)
        #expect(!finding.preselected)
    }

    @Test func oneItemThatCannotBePlannedRefusesTheWholePick() {
        #expect(ManualTrash.finding(for: [], home: F.home) == nil)
        #expect(ManualTrash.finding(for: [item("Movies/a.mov"), item("Movies/b.mov", inode: nil)], home: F.home) == nil)
        let outside = Item(url: URL(fileURLWithPath: "/Volumes/Other/c.mov"), bytes: 1, inode: 1, modified: nil)
        #expect(ManualTrash.finding(for: [item("Movies/a.mov"), outside], home: F.home) == nil)
    }

    @Test func theSheetListsOneTrashActionPerItemAndTheOutcomeNamesWhatWent() async throws {
        let cleaner = CleanUpRecordingCleaner(limit: 1)
        let model = CleanUpViewModel(cleaner: cleaner, planBuilder: F.builder, home: F.home, ignoreRule: { _ in })
        let picked = [item("Movies/a.mov"), item("Downloads/b.zip")]
        #expect(model.canReviewManualTrash(picked))
        #expect(!model.canReviewManualTrash([Item]()))
        model.reviewManualTrash(picked)

        let sheet = try #require(model.confirmation)
        #expect(sheet.rows.map(\.target) == ["~/Movies/a.mov", "~/Downloads/b.zip"])
        #expect(sheet.rows.allSatisfy { $0.action.method == .trash && $0.ruleName == ManualTrash.ruleName })
        #expect(ManualTrash.rule(covering: sheet.plan, home: F.home)?.detect.paths == ["~/Movies/a.mov", "~/Downloads/b.zip"])

        model.confirm()
        await model.waitForRun()
        #expect(model.outcome?.removedURLs == [picked[0].url], "only what the run reports as done")
    }
}
