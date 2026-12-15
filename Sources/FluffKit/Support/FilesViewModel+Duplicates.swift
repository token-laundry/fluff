import Foundation

/// Lets through one progress report per interval, and always the last one, so a search that
/// reports after every buffer does not flood the main thread.
final class DuplicateProgressGate: @unchecked Sendable {
    private let lock = NSLock()
    private var last: ContinuousClock.Instant?
    private let interval: Duration

    init(interval: Duration = .milliseconds(100)) {
        self.interval = interval
    }

    func passes(_ progress: DuplicateProgress) -> Bool {
        let now = ContinuousClock.now
        return lock.withLock {
            let isLast = progress.filesHashed >= progress.totalFiles
            if !isLast, let last, now - last < interval { return false }
            last = now
            return true
        }
    }
}

// The duplicate half of the Files screen: the search, the ticks and the plan input.
extension FilesViewModel {
    // MARK: Search

    public var isSearchingDuplicates: Bool {
        if case .searching = duplicateState { return true }
        return false
    }

    /// Why a search cannot start, or nil when it can.
    public var searchUnavailableReason: String? {
        if !hasScan { return "Scan first. The search compares files the last scan listed." }
        if isSearchingDuplicates { return "A search is running." }
        if cleanUp.phase != .choosing { return "A cleanup is open. Finish or close it first." }
        return nil
    }

    /// Starts a search over the files of the last scan. Only a press of the button gets here:
    /// the search reads file contents. Hashing runs in a detached task. An earlier result and
    /// its ticks are dropped.
    public func startDuplicateSearch() {
        guard searchUnavailableReason == nil, let input = scanInput else { return }
        searchGeneration += 1
        let generation = searchGeneration
        duplicateGroups = []
        duplicateSkipped = []
        ticked = []
        duplicateNotice = nil
        duplicateState = .searching(nil)

        let find = services.findDuplicates
        let home = home
        let gate = DuplicateProgressGate()
        let report: @Sendable (DuplicateProgress) -> Void = { [weak self] progress in
            guard gate.passes(progress) else { return }
            Task { @MainActor in self?.take(progress, generation: generation) }
        }
        searchTask = Task { [weak self] in
            let work = Task.detached(priority: .utility) {
                let candidates = DuplicateFinder.candidates(in: input.tree, matched: input.matched, home: home)
                try Task.checkCancellation()
                return try await find(candidates, report)
            }
            let result = await withTaskCancellationHandler {
                await work.result
            } onCancel: {
                work.cancel()
            }
            guard let self, self.searchGeneration == generation else { return }
            self.searchTask = nil
            switch result {
            case .success(let found):
                self.duplicateGroups = found.groups
                self.duplicateSkipped = found.skipped
                self.duplicateState = .finished
                self.requestChecks(found.groups.flatMap(\.copies).map(\.item))
            case .failure(let error):
                self.duplicateState = error is CancellationError ? .idle : .failed(error.localizedDescription)
            }
        }
    }

    private func take(_ progress: DuplicateProgress, generation: Int) {
        guard searchGeneration == generation, case .searching(let current) = duplicateState else { return }
        // Reports hop threads, so one can overtake another. Progress never goes back.
        if let current, progress.bytesHashed < current.bytesHashed { return }
        duplicateState = .searching(progress)
    }

    /// Stops the search. The screen is back at the start at once, the detached work ends
    /// between two buffers at the latest.
    public func cancelDuplicateSearch() {
        guard isSearchingDuplicates else { return }
        searchGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        duplicateState = .idle
    }

    /// Waits for a running search to end. For tests.
    public func waitForDuplicateSearch() async {
        await searchTask?.value
    }

    // MARK: Ticks

    /// Sum over the groups: the most that removing all copies but one of each could free.
    public var duplicateReclaimableBytes: Int64 { duplicateGroups.reduce(0) { $0 + $1.reclaimableBytes } }

    public func isTicked(_ copy: DuplicateCopy) -> Bool { ticked.contains(copy.id) }

    /// Why `copy` cannot be ticked, or nil when it can. A view only copy never can, and
    /// neither can the last unticked copy of its group. A ticked copy can always be unticked.
    public func tickBlockedReason(_ copy: DuplicateCopy, in group: DuplicateGroup) -> String? {
        if ticked.contains(copy.id) { return nil }
        if let reason = unavailableReason(for: copy.id) { return reason }
        if group.copies.filter({ !ticked.contains($0.id) }).count <= 1 { return FilesText.lastCopy }
        return nil
    }

    public func canTick(_ copy: DuplicateCopy, in group: DuplicateGroup) -> Bool {
        tickBlockedReason(copy, in: group) == nil
    }

    public func setTicked(_ copy: DuplicateCopy, in group: DuplicateGroup, _ isTicked: Bool) {
        guard cleanUp.phase == .choosing, !isPreparingReview, group.copies.contains(copy) else { return }
        if isTicked {
            guard canTick(copy, in: group) else { return }
            ticked.insert(copy.id)
        } else {
            ticked.remove(copy.id)
        }
    }

    /// Why the "Keep newest" and "Keep oldest" helpers cannot run, or nil. They wait for the
    /// guard, so that what they tick does not depend on how far the checks have got.
    public var keepUnavailableReason: String? {
        if duplicateGroups.isEmpty { return "No duplicates to pick from." }
        if isChecking { return "Checking which files may be moved to the Trash." }
        if cleanUp.phase != .choosing || isPreparingReview { return "A cleanup is open. Finish or close it first." }
        return nil
    }

    /// Ticks every copy of `group` but the one `strategy` keeps, and unticks that one. View
    /// only copies are never ticked, so they stay as well.
    public func keep(_ strategy: DuplicateKeepStrategy, in group: DuplicateGroup) {
        guard keepUnavailableReason == nil else { return }
        applyKeep(strategy, to: group)
    }

    /// The same for every group.
    public func keepAll(_ strategy: DuplicateKeepStrategy) {
        guard keepUnavailableReason == nil else { return }
        for group in duplicateGroups { applyKeep(strategy, to: group) }
    }

    private func applyKeep(_ strategy: DuplicateKeepStrategy, to group: DuplicateGroup) {
        ticked.subtract(group.copies.map(\.id))
        let remove = DuplicateSelection.copiesToRemove(in: group, strategy: strategy)
        ticked.formUnion(remove.filter { trashability(for: $0.id) == .allowed }.map(\.id))
    }

    public func clearTicks() {
        guard cleanUp.phase == .choosing, !isPreparingReview else { return }
        ticked = []
    }

    /// The ticked copies, in list order.
    public var tickedCopies: [DuplicateCopy] {
        duplicateGroups.flatMap(\.copies).filter { ticked.contains($0.id) }
    }

    /// Allocated bytes of the ticked copies: the most that trashing them can free.
    public var tickedBytes: Int64 { tickedCopies.reduce(0) { $0 + $1.allocatedBytes } }

    public func tickedCount(in group: DuplicateGroup) -> Int {
        group.copies.filter { ticked.contains($0.id) }.count
    }

    // MARK: Plan input

    /// Why "Move to Trash" cannot act on the ticks, or nil when it can.
    public var duplicateTrashUnavailableReason: String? {
        if ticked.isEmpty { return "Tick the copies to remove first." }
        if isPreparingReview { return "Comparing the ticked files with the disk." }
        if let reason = removalUnavailableReason { return reason }
        if !cleanUp.canReviewManualTrash(tickedCopies.map(\.item)) {
            return "Only files inside your home folder can be moved to the Trash from here."
        }
        return nil
    }

    public func dismissDuplicateNotice() {
        duplicateNotice = nil
    }

    /// Opens the confirmation sheet for the ticked copies. Nothing is moved here.
    ///
    /// First the Kit refuses a selection that would take every copy of a group. Then every
    /// ticked copy, and every copy that stays in a group with a tick, is compared with the
    /// disk off the main thread: same inode, size and modification time as when it was hashed.
    /// A copy that changed is no known duplicate any more and leaves the list. A group in
    /// which no staying copy is unchanged loses its ticks. If anything changed the sheet does
    /// not open: the notice says so and the user reviews the selection again.
    public func reviewDuplicateTrash() async {
        guard duplicateTrashUnavailableReason == nil else { return }
        let groups = duplicateGroups
        let selection = tickedCopies
        do {
            try DuplicateSelection.validate(selection.map(\.url), in: groups)
        } catch {
            // The screen never lets this happen. Give every such group its copies back.
            for group in error.groups { ticked.subtract(group.copies.map(\.id)) }
            duplicateNotice = "Every copy of a group was ticked. At least one always stays, so those ticks were cleared."
            return
        }

        isPreparingReview = true
        let affected = groups.filter { tickedCount(in: $0) > 0 }
        let isUnchanged = services.isUnchanged
        let changed = await Task.detached(priority: .userInitiated) {
            Set(affected.flatMap(\.copies).filter { !isUnchanged($0) }.map(\.id))
        }.value
        isPreparingReview = false
        // The list may have moved on while the disk was read.
        guard duplicateGroups == groups, tickedCopies == selection, duplicateTrashUnavailableReason == nil else { return }

        if !changed.isEmpty {
            for group in affected where group.copies.allSatisfy({ ticked.contains($0.id) || changed.contains($0.id) }) {
                ticked.subtract(group.copies.map(\.id))
            }
            remove(changed, duplicatesOnly: true)
            duplicateNotice = FilesText.changedNotice(changed.count)
            return
        }
        duplicateNotice = nil
        cleanUp.reviewManualTrash(selection.map(\.item))
    }
}
