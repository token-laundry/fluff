import Foundation
import FluffKit

/// What the History screen reads and the one thing it can change: putting an item back from
/// the Trash. Behind a protocol so fake data mode never looks at the real files or the Trash.
protocol HistoryProviding: Sendable {
    /// Home folder path, shortened to `~` in what is shown.
    var home: String { get }
    /// One sample per day, oldest first.
    func samples() throws -> [HistorySample]
    /// Every line of the action log.
    func entries() throws -> [ActionLogEntry]
    /// Whether the item of a trash line is still in the Trash.
    func presence(of entry: ActionLogEntry) -> HistoryTrashPresence
    /// Moves the item of a trash line back to where it came from.
    func restore(_ entry: ActionLogEntry) throws(TrashRestoreError)
    /// Display name of a rule, nil when the catalog does not have it.
    func ruleName(_ id: String) -> String?
    /// Chart group of a history key, nil when it is not a rule.
    func category(_ id: String) -> OverviewCategory?
}

/// The real files: `history.jsonl`, `actions.jsonl` at their default places, and the Trash
/// through `TrashRestorer`.
struct HistoryLiveProvider: HistoryProviding {
    let home: String
    private let log: ActionLog
    private let rules: [String: Rule]

    init() {
        home = FileManager.default.homeDirectoryForCurrentUser.path
        log = ActionLog(fileURL: ActionLog.defaultFileURL())
        let catalog = try? RuleCatalog.bundled()
        rules = Dictionary(uniqueKeysWithValues: (catalog?.rules ?? []).map { ($0.id, $0) })
    }

    func samples() throws -> [HistorySample] {
        try HistoryStore(fileURL: HistoryStore.defaultFileURL()).load()
    }

    func entries() throws -> [ActionLogEntry] {
        try log.entries()
    }

    func presence(of entry: ActionLogEntry) -> HistoryTrashPresence {
        HistoryActions.trashPresence(of: entry)
    }

    func restore(_ entry: ActionLogEntry) throws(TrashRestoreError) {
        try TrashRestorer(log: log).restore(entry)
    }

    /// An item trashed from Explore has no catalog rule. It goes by the name the sheet showed.
    func ruleName(_ id: String) -> String? {
        id == ManualTrash.ruleID ? ManualTrash.ruleName : rules[id]?.name
    }

    func category(_ id: String) -> OverviewCategory? { rules[id].map { OverviewCategory($0.category) } }
}

/// Sample history for fake data mode and previews. Keeps everything in memory: a restore only
/// adds a line to its own list, and nothing on disk or in the Trash is read or moved.
final class HistoryFakeProvider: HistoryProviding, @unchecked Sendable {
    /// One instance per launch, so a pretend restore stays visible when the screen reopens.
    static let shared = HistoryFakeProvider()

    let home = SampleData.homeURL.path
    private let lock = NSLock()
    private var log: [ActionLogEntry]
    private let history: [HistorySample]
    private let outcomes: [UUID: TrashRestoreError]
    private let gone: Set<UUID>
    private let rules: [String: Rule]

    init(now: Date = .now, empty: Bool = false) {
        let sample = HistorySampleData(now: now)
        log = empty ? [] : sample.entries
        history = empty ? [] : sample.samples
        outcomes = sample.outcomes
        gone = sample.gone
        rules = Dictionary(SampleData.findings.map { ($0.rule.id, $0.rule) }) { first, _ in first }
    }

    func samples() throws -> [HistorySample] { history }

    func entries() throws -> [ActionLogEntry] { lock.withLock { log } }

    func presence(of entry: ActionLogEntry) -> HistoryTrashPresence {
        gone.contains(entry.id) ? .missing : .present
    }

    func restore(_ entry: ActionLogEntry) throws(TrashRestoreError) {
        guard entry.isTrashed else { throw .notRestorable }
        if let error = outcomes[entry.id] { throw error }
        let done: Bool = lock.withLock {
            if log.contains(where: { $0.method == .restore && $0.restores == entry.id }) { return false }
            log.append(
                ActionLogEntry(
                    time: .now, actionID: nil, ruleID: entry.ruleID, method: .restore, path: entry.path,
                    estimatedBytes: entry.estimatedBytes, bytes: entry.bytes, result: .done,
                    trashPath: entry.trashPath, restores: entry.id
                )
            )
            return true
        }
        if !done { throw .notRestorable }
    }

    func ruleName(_ id: String) -> String? { rules[id]?.name }

    func category(_ id: String) -> OverviewCategory? { rules[id].map { OverviewCategory($0.category) } }
}

/// The sample history: free space that drifts down with one cleanup in between, and a log
/// with one line of every kind. Paths are placeholders below the sample home folder.
struct HistorySampleData {
    let samples: [HistorySample]
    let entries: [ActionLogEntry]
    /// Trash lines whose pretend restore fails, and how.
    let outcomes: [UUID: TrashRestoreError]
    /// Trash lines whose item left the Trash.
    let gone: Set<UUID>

    init(now: Date) {
        let gb: Int64 = 1_000_000_000
        let mb: Int64 = 1_000_000
        let findings = SampleData.findings
        let days = 60

        samples = (0..<days).map { index in
            let age = days - 1 - index
            let date = now.addingTimeInterval(-Double(age) * 86_400)
            // Drifts down, a cleanup 20 days ago gives some back, a small weekly wave on top.
            var free = SampleData.healthReport.free + Int64(age) * 900 * mb
            if age > 20 { free -= 22 * gb }
            free += Int64((sin(Double(index) / 3) * 1.5 * Double(gb)).rounded())
            var rules: [String: Int64] = [:]
            if index % 2 == 0 || age < 7 {
                for (offset, finding) in findings.enumerated() {
                    let growth = 0.55 + 0.45 * Double(index) / Double(days - 1)
                    let dip = age > 20 || offset % 2 == 1 ? 1.0 : 0.7
                    rules[finding.rule.id] = Int64(Double(finding.bytes) * growth * dip)
                }
            }
            return HistorySample(day: HistoryDay.string(for: date), free: free, rules: rules)
        }

        let home = SampleData.homeURL.path
        func line(
            _ method: ActionLogMethod, hoursAgo: Double, rule: String, path: String?, bytes: Int64,
            result: ActionLogResult = .done, reason: String? = nil, detail: String? = nil,
            command: [String]? = nil, restores: UUID? = nil
        ) -> ActionLogEntry {
            let trashed = method == .trash && result == .done
            return ActionLogEntry(
                time: now.addingTimeInterval(-hoursAgo * 3600),
                actionID: nil,
                ruleID: "sample." + rule,
                method: method,
                path: path.map { home + "/" + $0 },
                command: command,
                estimatedBytes: bytes,
                bytes: result == .done ? bytes : nil,
                result: result,
                reason: reason,
                detail: detail,
                trashPath: trashed ? path.map { home + "/.Trash/" + ($0 as NSString).lastPathComponent } : nil,
                restores: restores
            )
        }

        let restorable = line(.trash, hoursAgo: 2, rule: "ai-models", path: "Library/Application Support/sample-models/large-model.bin", bytes: 6_400 * mb)
        let occupied = line(.trash, hoursAgo: 2.1, rule: "stale-node-modules", path: "Projects/old-site/node_modules", bytes: 1_900 * mb)
        let emptied = line(.trash, hoursAgo: 26, rule: "wallpaper-videos", path: "Library/Application Support/sample-wallpaper/a-folder-with-a-rather-long-name/and-another-level-below-it/videos/sunrise-over-the-sample-coast.mov", bytes: 820 * mb)
        let vanished = line(.trash, hoursAgo: 20 * 24, rule: "ai-models", path: "Library/Application Support/sample-models/old-model.bin", bytes: 9_100 * mb)
        let putBack = line(.trash, hoursAgo: 20 * 24 + 1, rule: "stale-node-modules", path: "Projects/prototype/node_modules", bytes: 2_300 * mb)

        entries = [
            restorable,
            occupied,
            line(.delete, hoursAgo: 2.2, rule: "package-downloads", path: "Library/Caches/sample-package-manager", bytes: 1_700 * mb),
            line(.command, hoursAgo: 2.3, rule: "build-cache", path: nil, bytes: 11 * gb, command: ["sample-tool", "clean", "-cache"]),
            emptied,
            line(.delete, hoursAgo: 26.1, rule: "app-cache", path: "Library/Caches/sample-app/thumbnails", bytes: 310 * mb, result: .failed, detail: "The folder is in use by another app."),
            line(.delete, hoursAgo: 26.2, rule: "package-downloads", path: "Documents/Projects", bytes: 4 * gb, result: .refused, reason: "protectedPath", detail: "The path is inside a protected folder."),
            vanished,
            putBack,
            line(.restore, hoursAgo: 19 * 24, rule: "stale-node-modules", path: "Projects/prototype/node_modules", bytes: 2_300 * mb, restores: putBack.id),
            line(.command, hoursAgo: 20 * 24 + 2, rule: "container-images", path: nil, bytes: 12 * gb, command: ["sample-container", "image", "prune", "--all"]),
        ]
        outcomes = [occupied.id: .destinationExists, emptied.id: .trashedItemMissing]
        gone = [vanished.id]
    }
}
