import Foundation
import FluffKit
import Observation

/// A restore that did not happen, for the alert.
struct HistoryRestoreFailure: Identifiable, Equatable {
    let id: UUID
    let title: String
    let message: String
}

/// State of the History screen. Reads through a `HistoryProviding`, off the main actor, and
/// leaves all grouping and wording to `FluffKit`.
@MainActor
@Observable
final class HistoryModel {
    private(set) var samples: [HistorySample] = []
    private(set) var groups: [HistoryActionGroup] = []
    private(set) var isLoaded = false
    /// Why the history file could not be read. Nil when it was.
    private(set) var samplesError: String?
    /// Why the action log could not be read. Nil when it was.
    private(set) var actionsError: String?

    /// The row waiting for a yes or no in the confirmation dialog.
    var pendingRestore: HistoryActionRow?
    /// The last restore that failed, shown as an alert.
    var restoreFailure: HistoryRestoreFailure?
    /// Failure reasons per row, kept under the row until the next reload succeeds for it.
    private(set) var rowFailures: [UUID: String] = [:]
    private(set) var restoringID: UUID?

    private let provider: any HistoryProviding

    init(provider: any HistoryProviding) {
        self.provider = provider
    }

    private struct Snapshot: Sendable {
        var samples: [HistorySample] = []
        var groups: [HistoryActionGroup] = []
        var samplesError: String?
        var actionsError: String?
    }

    func load() async {
        let provider = provider
        let snapshot = await Task.detached(priority: .userInitiated) { () -> Snapshot in
            var snapshot = Snapshot()
            do {
                snapshot.samples = try provider.samples()
            } catch {
                snapshot.samplesError = error.localizedDescription
            }
            do {
                let rows = HistoryActions.rows(
                    entries: try provider.entries(),
                    ruleName: provider.ruleName,
                    home: provider.home,
                    presence: provider.presence
                )
                snapshot.groups = HistoryActions.groups(rows, now: Date())
            } catch {
                snapshot.actionsError = error.localizedDescription
            }
            return snapshot
        }.value
        samples = snapshot.samples
        groups = snapshot.groups
        samplesError = snapshot.samplesError
        actionsError = snapshot.actionsError
        isLoaded = true
    }

    /// Puts the item of `row` back. Called only after the user confirmed.
    func restore(_ row: HistoryActionRow) async {
        guard restoringID == nil, row.canRestore else { return }
        restoringID = row.id
        let provider = provider
        let entry = row.entry
        let error = await Task.detached(priority: .userInitiated) { () -> TrashRestoreError? in
            do throws(TrashRestoreError) {
                try provider.restore(entry)
                return nil
            } catch {
                return error
            }
        }.value
        restoringID = nil

        if let error {
            let message = HistoryActions.restoreFailureText(error, target: row.target)
            rowFailures[row.id] = message
            restoreFailure = HistoryRestoreFailure(id: row.id, title: "\(row.title) was not put back", message: message)
        } else {
            rowFailures[row.id] = nil
        }
        await load()
    }

    func categoryPoints(_ samples: [HistorySample]) -> [HistoryCategoryPoint] {
        HistoryCharts.categoryPoints(samples, category: provider.category)
    }
}
