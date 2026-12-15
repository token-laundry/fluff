import Foundation
import Observation

/// The two lists of the Files screen.
public enum FilesTab: String, Sendable, CaseIterable, Identifiable {
    case largeAndOld
    case duplicates

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .largeAndOld: "Large and old"
        case .duplicates: "Duplicates"
        }
    }
}

/// How long a file must have been left alone to be listed.
public enum FilesAgeFilter: String, Sendable, CaseIterable, Identifiable {
    case any
    case month
    case halfYear
    case year
    case twoYears

    public var id: String { rawValue }

    /// Nil leaves the age out of the decision.
    public var minimumDays: Int? {
        switch self {
        case .any: nil
        case .month: 30
        case .halfYear: 182
        case .year: 365
        case .twoYears: 730
        }
    }

    public var title: String {
        switch self {
        case .any: "Any age"
        case .month: "Older than a month"
        case .halfYear: "Older than 6 months"
        case .year: "Older than a year"
        case .twoYears: "Older than 2 years"
        }
    }
}

/// The smallest file the large files list shows, as a multiple of `LargeFiles.minimumBytes`.
/// Titles format the product, so no size is written into copy.
public enum FilesSizeFilter: Int64, Sendable, CaseIterable, Identifiable {
    case base = 1
    case fiveTimes = 5
    case tenTimes = 10
    case fiftyTimes = 50

    public var id: Int64 { rawValue }
    public var minimumBytes: Int64 { LargeFiles.minimumBytes * rawValue }
    public var title: String { "At least \(ByteFormat.string(minimumBytes))" }
}

/// Whether a listed file may go to the Trash, as far as the guard says right now.
public enum FileTrashability: Sendable, Equatable {
    /// The guard has not been asked yet. The file cannot be ticked or trashed meanwhile.
    case checking
    case allowed
    /// The guard would refuse it. The file stays listed, with Reveal in Finder only.
    case viewOnly(RefusalReason)
}

/// Where a duplicate search stands.
public enum DuplicateSearchState: Sendable, Equatable {
    /// Not run yet, or cancelled.
    case idle
    /// Running. Progress is nil until the first report arrives.
    case searching(DuplicateProgress?)
    /// Done. The groups and the skipped files are in the view model.
    case finished
    case failed(String)
}

/// What the Files screen needs from the disk. Every closure only reads, and all of them are
/// called off the main thread.
public struct FilesServices: Sendable {
    public typealias Search = @Sendable ([URL], @escaping @Sendable (DuplicateProgress) -> Void) async throws -> DuplicateScanResult

    /// `ManualTrash.refusal`: why the guard would refuse the file, or nil. May run git.
    public var refusal: @Sendable (Item) -> RefusalReason?
    /// `DuplicateFinder.find`. Reads file contents.
    public var findDuplicates: Search
    /// `DuplicateFinder.isUnchanged`.
    public var isUnchanged: @Sendable (DuplicateCopy) -> Bool

    public init(
        refusal: @escaping @Sendable (Item) -> RefusalReason?,
        findDuplicates: @escaping Search,
        isUnchanged: @escaping @Sendable (DuplicateCopy) -> Bool
    ) {
        self.refusal = refusal
        self.findDuplicates = findDuplicates
        self.isUnchanged = isUnchanged
    }

    /// The real disk below `home`: the standard guard and the duplicate finder.
    public static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> FilesServices {
        let safetyGuard = ExecutorFactory.standardGuard(home: home)
        let finder = DuplicateFinder()
        return FilesServices(
            refusal: { ManualTrash.refusal(for: $0, home: home, safetyGuard: safetyGuard) },
            findDuplicates: { try await finder.find($0, progress: $1) },
            isUnchanged: { finder.isUnchanged($0) }
        )
    }
}

/// Copy of the Files screen that depends on a decision, kept next to the decisions.
public enum FilesText {
    /// Why a file is view only, in plain words.
    public static func viewOnly(_ reason: RefusalReason) -> String {
        switch reason {
        case .denylisted:
            "View only. Fluff never removes anything in protected folders such as Documents, Desktop and Pictures. Use Finder for this file."
        case .containsGitTrackedFiles: "View only. A git repository tracks this file."
        case .identityChanged: "View only. This file changed since it was scanned. Scan again."
        case .outsideHome: "View only. This file is outside your home folder."
        case .symlinkEscape: "View only. A symbolic link on the way to this file leads somewhere else."
        case .owningAppRunning: "View only for now. The app that owns this file is running."
        case .outsideRuleRoot, .catalogUnavailable:
            "View only. Fluff could not confirm that this file may be moved to the Trash."
        }
    }

    public static let checking = "Checking whether this file may be moved to the Trash."
    public static let lastCopy = "At least one copy of a group always stays. Untick another copy first."
    public static let sampleData = "Sample data has no files on disk."

    /// `3 months`, `today`, `12 days`. Nil when the scan has no date for the file.
    public static func age(days: Int?) -> String? {
        guard let days else { return nil }
        switch days {
        case 0: return "today"
        case 1: return "1 day"
        case 2..<60: return "\(days) days"
        case 60..<730: return "\(days / 30) months"
        default: return "\(days / 365) years"
        }
    }

    public static func skipReason(_ reason: DuplicateSkipReason) -> String {
        switch reason {
        case .unreadable: "Could not be read"
        case .dataless: "Stored in the cloud, not downloaded"
        case .changed: "Changed while it was read"
        }
    }

    /// `2 files changed since they were compared and are no longer listed as duplicates. ...`
    public static func changedNotice(_ count: Int) -> String {
        let files = count == 1 ? "1 file has" : "\(count) files have"
        let those = count == 1 ? "It is" : "They are"
        return "\(files) changed since the search. \(those) no longer listed as a duplicate and nothing was moved. Check the selection and try again."
    }
}

/// Everything behind the Files screen: the large files list with its filters, the duplicate
/// search with its ticks, which files are view only, and what goes into a plan.
///
/// It removes nothing. "Move to Trash" hands the picked files to `CleanUpViewModel`, which
/// opens the confirmation sheet every cleanup uses, and only that sheet can start a run.
@MainActor
@Observable
public final class FilesViewModel {
    // MARK: Dependencies

    public let home: URL
    public let cleanUp: CleanUpViewModel
    /// False on sample data. Nothing can be sent to the Trash then.
    public let removalEnabled: Bool
    let services: FilesServices
    /// The clock, replaceable in tests.
    public var now: @MainActor () -> Date = { Date() }

    public init(cleanUp: CleanUpViewModel, services: FilesServices, home: URL, removalEnabled: Bool = true) {
        self.cleanUp = cleanUp
        self.services = services
        self.home = home
        self.removalEnabled = removalEnabled
    }

    // MARK: State

    public var tab: FilesTab = .largeAndOld

    /// Whether a finished scan has been taken in.
    public private(set) var hasScan = false
    private var tree: SizeTree?
    private var matched: [URL] = []

    /// Every large file of the last scan, largest first.
    public private(set) var largeFiles: [LargeFile] = []
    /// Nil shows every kind.
    public var kindFilter: FileContentKind?
    public var ageFilter: FilesAgeFilter = .any
    public var sizeFilter: FilesSizeFilter = .base
    public var sort: LargeFileSort = .size
    /// Ids of the rows selected in the large files list.
    public var largeSelection: Set<String> = []

    /// Path to what the guard said. A path that is missing has not been asked about yet.
    public private(set) var trashability: [String: FileTrashability] = [:]
    private var pendingChecks: [Item] = []
    private var checkTask: Task<Void, Never>?
    private var checkGeneration = 0
    /// Files the guard is asked about in one go, off the main thread.
    static let checkBatch = 24

    public internal(set) var duplicateState: DuplicateSearchState = .idle
    /// Largest `reclaimableBytes` first.
    public internal(set) var duplicateGroups: [DuplicateGroup] = []
    public internal(set) var duplicateSkipped: [DuplicateSkippedFile] = []
    /// Ids of the copies ticked for the Trash. Never every copy of a group.
    public internal(set) var ticked: Set<String> = []
    /// Set when ticked files were dropped because they changed. The screen shows it.
    public internal(set) var duplicateNotice: String?
    /// True while the ticked copies are compared with the disk before the sheet opens.
    public internal(set) var isPreparingReview = false
    var searchTask: Task<Void, Never>?
    var searchGeneration = 0

    // MARK: Scan

    /// Takes in a finished scan. The large files list is rebuilt from it. A finished duplicate
    /// search is kept: its copies carry their own identity and are compared with the disk
    /// again before anything is planned.
    ///
    /// - Parameter matched: Paths the rules matched, `findings.matchedURLs`.
    public func setScan(tree: SizeTree, matched: [URL]) {
        self.tree = tree
        self.matched = matched
        hasScan = true
        largeFiles = LargeFiles.list(in: tree, matched: matched, home: home, now: now())
        let ids = Set(largeFiles.map(\.id))
        largeSelection.formIntersection(ids)
        // The scan recorded new inodes, so every earlier answer of the guard is out of date.
        checkGeneration += 1
        pendingChecks = []
        trashability = [:]
        requestChecks(largeFiles.map(\.item) + duplicateGroups.flatMap(\.copies).map(\.item))
    }

    var scanInput: (tree: SizeTree, matched: [URL])? {
        tree.map { ($0, matched) }
    }

    // MARK: Large and old

    public var largeFilter: LargeFileFilter {
        LargeFileFilter(
            minimumBytes: sizeFilter.minimumBytes, minimumAgeDays: ageFilter.minimumDays, kinds: kindFilter.map { [$0] })
    }

    /// The list as shown: filtered, then sorted.
    public var visibleLargeFiles: [LargeFile] {
        LargeFiles.sorted(LargeFiles.filtered(largeFiles, by: largeFilter), by: sort)
    }

    /// Kinds that have files, for the filter control.
    public var availableKinds: [FileContentKind] {
        let present = Set(largeFiles.map(\.kind))
        return FileContentKind.allCases.filter(present.contains)
    }

    public var visibleLargeBytes: Int64 { visibleLargeFiles.reduce(0) { $0 + $1.bytes } }

    /// The selected rows the list shows right now, in list order. A row a filter hides is
    /// never acted on.
    public var selectedLargeFiles: [LargeFile] {
        visibleLargeFiles.filter { largeSelection.contains($0.id) }
    }

    /// The selected files the guard would let go. Only these reach a plan.
    public var largeTrashCandidates: [LargeFile] {
        selectedLargeFiles.filter { trashability(for: $0.id) == .allowed }
    }

    /// Why "Move to Trash" cannot act on the selection, or nil when it can.
    public var largeTrashUnavailableReason: String? {
        let selected = selectedLargeFiles
        if selected.isEmpty { return "Select a file first." }
        if let reason = removalUnavailableReason { return reason }
        let candidates = largeTrashCandidates
        if candidates.isEmpty {
            if selected.count == 1 { return unavailableReason(for: selected[0].id) }
            return selected.contains { trashability(for: $0.id) == .checking }
                ? FilesText.checking : "Every selected file is view only."
        }
        if !cleanUp.canReviewManualTrash(candidates.map(\.item)) {
            return "Only files inside your home folder can be moved to the Trash from here."
        }
        return nil
    }

    /// Opens the confirmation sheet with one Trash action per selected file the guard would
    /// let go. View only files in the selection are left out. Nothing is moved here.
    public func reviewLargeTrash() {
        guard largeTrashUnavailableReason == nil else { return }
        cleanUp.reviewManualTrash(largeTrashCandidates.map(\.item))
    }

    // MARK: View only

    public func trashability(for id: String) -> FileTrashability {
        trashability[id] ?? .checking
    }

    /// Why the file with this id cannot be ticked or trashed, or nil when the guard allows it.
    public func unavailableReason(for id: String) -> String? {
        switch trashability(for: id) {
        case .allowed: nil
        case .checking: FilesText.checking
        case .viewOnly(let reason): FilesText.viewOnly(reason)
        }
    }

    /// True while the guard still has files to answer for.
    public var isChecking: Bool { checkTask != nil }

    /// What stops any removal from this screen right now, whatever is picked.
    public var removalUnavailableReason: String? {
        if !removalEnabled { return FilesText.sampleData }
        if !cleanUp.canClean { return "Not available yet." }
        if cleanUp.phase != .choosing { return "Another cleanup is open. Finish or close it first." }
        if cleanUp.scanIsTooOld { return "This scan is more than a day old. Scan again first." }
        return nil
    }

    /// Asks the guard about `items` in batches, off the main thread. Answers arrive in
    /// `trashability`. Files that already have an answer are not asked about again.
    func requestChecks(_ items: [Item]) {
        var queued = Set(pendingChecks.map(\.id))
        pendingChecks += items.filter { trashability[$0.id] == nil && queued.insert($0.id).inserted }
        guard checkTask == nil, !pendingChecks.isEmpty else { return }
        let refusal = services.refusal
        checkTask = Task { [weak self] in
            while let self, !self.pendingChecks.isEmpty {
                let generation = self.checkGeneration
                let batch = Array(self.pendingChecks.prefix(Self.checkBatch))
                let answers = await Task.detached(priority: .utility) {
                    batch.map { ($0.id, refusal($0)) }
                }.value
                // A new scan arrived meanwhile: these answers are about the old one.
                guard self.checkGeneration == generation else { continue }
                self.pendingChecks.removeFirst(min(batch.count, self.pendingChecks.count))
                for (id, reason) in answers {
                    self.trashability[id] = reason.map(FileTrashability.viewOnly) ?? .allowed
                }
            }
            self?.checkTask = nil
        }
    }

    /// Waits until the guard has answered for every listed file. For tests.
    public func waitForChecks() async {
        await checkTask?.value
    }

    // MARK: After a run

    /// Drops what a finished run removed from both lists. A group left with one copy is no
    /// group any more and goes with it.
    public func runFinished(_ outcome: CleanUpOutcome) {
        remove(Set(outcome.removedURLs.map(\.path)))
    }

    /// - Parameter duplicatesOnly: The files are still on disk and only stopped being known
    ///   duplicates, so the large files list keeps them.
    func remove(_ paths: Set<String>, duplicatesOnly: Bool = false) {
        guard !paths.isEmpty else { return }
        if !duplicatesOnly {
            largeFiles.removeAll { paths.contains($0.id) }
            largeSelection.subtract(paths)
        }
        duplicateGroups = duplicateGroups.compactMap { group in
            let copies = group.copies.filter { !paths.contains($0.id) }
            guard copies.count != group.copies.count else { return group }
            guard copies.count > 1 else {
                ticked.subtract(group.copies.map(\.id))
                return nil
            }
            return DuplicateGroup(digest: group.digest, logicalBytes: group.logicalBytes, copies: copies)
        }
        duplicateGroups.sort {
            $0.reclaimableBytes != $1.reclaimableBytes
                ? $0.reclaimableBytes > $1.reclaimableBytes : $0.copies[0].url.path < $1.copies[0].url.path
        }
        ticked.subtract(paths)
        if !duplicatesOnly {
            for path in paths { trashability[path] = nil }
        }
    }
}
