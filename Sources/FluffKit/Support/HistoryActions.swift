import Foundation

/// Whether a trashed item is still where the Trash put it.
public enum HistoryTrashPresence: Sendable, Equatable {
    case present
    case missing
    /// The Trash could not be read, for example without Full Disk Access.
    case unknown
}

/// Whether a line of the action log can be put back.
public enum HistoryRestoreState: Sendable, Equatable {
    /// Not a completed move to the Trash: a permanent deletion, a command, a failure.
    case notApplicable
    /// In the Trash, or the Trash cannot be read and a restore is worth trying.
    case available
    /// Put back already, at this time.
    case restored(Date)
    /// The item left the Trash, so there is nothing to put back.
    case goneFromTrash
}

/// What a row of the History list is about.
public enum HistoryActionKind: String, Sendable, Equatable {
    case trashed
    case deleted
    case command
    case restored
}

/// One row of the History list: a line of the action log, ready to show.
public struct HistoryActionRow: Sendable, Equatable, Identifiable {
    public var id: UUID { entry.id }
    public let entry: ActionLogEntry
    /// Rule name, or the rule id when the catalog no longer has the rule.
    public let title: String
    /// The path with the home folder shortened to `~`, or the command line.
    public let target: String
    public let kind: HistoryActionKind
    /// Measured bytes, or the scan estimate when nothing was measured.
    public let bytes: Int64
    public let restore: HistoryRestoreState

    public init(
        entry: ActionLogEntry,
        title: String,
        target: String,
        kind: HistoryActionKind,
        bytes: Int64,
        restore: HistoryRestoreState
    ) {
        self.entry = entry
        self.title = title
        self.target = target
        self.kind = kind
        self.bytes = bytes
        self.restore = restore
    }

    public var canRestore: Bool { restore == .available }

    /// True when the action was carried out and its effect still stands.
    public var countsAsCleaned: Bool {
        guard entry.result == .done, kind != .restored else { return false }
        if case .restored = restore { return false }
        return true
    }
}

/// The rows of one calendar day.
public struct HistoryActionGroup: Sendable, Equatable, Identifiable {
    public var id: String { day }
    /// Local calendar day, `yyyy-MM-dd`.
    public let day: String
    /// The date, led by "Today" or "Yesterday" for those two days and by the weekday otherwise.
    public let title: String
    /// Newest first.
    public let rows: [HistoryActionRow]

    public init(day: String, title: String, rows: [HistoryActionRow]) {
        self.day = day
        self.title = title
        self.rows = rows
    }

    /// Bytes of the cleanups that were carried out and not put back since.
    public var cleanedBytes: Int64 {
        rows.filter(\.countsAsCleaned).reduce(0) { $0 + $1.bytes }
    }

    public var cleanedCount: Int {
        rows.filter(\.countsAsCleaned).count
    }

    /// "3 cleanups, 4.9 GB", or nil when nothing on that day still stands.
    public var summary: String? {
        let count = cleanedCount
        guard count > 0 else { return nil }
        return "\(count == 1 ? "1 cleanup" : "\(count) cleanups"), \(ByteFormat.string(cleanedBytes))"
    }
}

/// Turns the action log into the History list. Pure except `trashPresence(of:)`, which the
/// caller passes in so tests and fake data never look at the real Trash.
public enum HistoryActions {
    // MARK: Rows

    /// One row per log line, newest first. Dry run lines are left out: they changed nothing.
    ///
    /// - Parameters:
    ///   - ruleName: Display name for a rule id, nil when the catalog does not know it.
    ///   - home: The home folder path, shortened to `~` in what is shown.
    ///   - presence: Whether the item of a trash line is still in the Trash.
    public static func rows(
        entries: [ActionLogEntry],
        ruleName: (String) -> String?,
        home: String,
        presence: (ActionLogEntry) -> HistoryTrashPresence
    ) -> [HistoryActionRow] {
        let restoredAt = restoreTimes(in: entries)
        return entries
            .filter { !$0.dryRun && $0.result != .planned }
            .sorted { $0.time > $1.time }
            .map { entry in
                HistoryActionRow(
                    entry: entry,
                    title: ruleName(entry.ruleID) ?? entry.ruleID,
                    target: target(of: entry, home: home),
                    kind: kind(of: entry.method),
                    bytes: max(0, entry.bytes ?? entry.estimatedBytes),
                    restore: restoreState(of: entry, restoredAt: restoredAt[entry.id], presence: presence)
                )
            }
    }

    /// Whether `entry` can be put back, given every line of the log it came from.
    public static func restoreState(
        of entry: ActionLogEntry,
        in entries: [ActionLogEntry],
        presence: (ActionLogEntry) -> HistoryTrashPresence
    ) -> HistoryRestoreState {
        restoreState(of: entry, restoredAt: restoreTimes(in: entries)[entry.id], presence: presence)
    }

    private static func restoreState(
        of entry: ActionLogEntry,
        restoredAt: Date?,
        presence: (ActionLogEntry) -> HistoryTrashPresence
    ) -> HistoryRestoreState {
        guard entry.isTrashed else { return .notApplicable }
        if let restoredAt { return .restored(restoredAt) }
        switch presence(entry) {
        case .present, .unknown: return .available
        case .missing: return .goneFromTrash
        }
    }

    /// When each trash line was put back, by the id of the trash line.
    private static func restoreTimes(in entries: [ActionLogEntry]) -> [UUID: Date] {
        var times: [UUID: Date] = [:]
        for entry in entries where entry.method == .restore && entry.result == .done && !entry.dryRun {
            guard let id = entry.restores else { continue }
            times[id] = max(times[id] ?? entry.time, entry.time)
        }
        return times
    }

    private static func kind(of method: ActionLogMethod) -> HistoryActionKind {
        switch method {
        case .trash: .trashed
        case .delete: .deleted
        // Git removed it, so it reads as a cleanup by the owning tool: no Put Back.
        case .command, .gitWorktree: .command
        case .restore: .restored
        }
    }

    private static func target(of entry: ActionLogEntry, home: String) -> String {
        if let path = entry.path { return displayPath(path, home: home) }
        if let command = entry.command, !command.isEmpty { return command.joined(separator: " ") }
        return ""
    }

    // MARK: Grouping

    /// Rows grouped by local calendar day, newest day first, rows inside a day newest first.
    public static func groups(
        _ rows: [HistoryActionRow],
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> [HistoryActionGroup] {
        var order: [String] = []
        var byDay: [String: [HistoryActionRow]] = [:]
        for row in rows.sorted(by: { $0.entry.time > $1.entry.time }) {
            let day = HistoryDay.string(for: row.entry.time, calendar: calendar)
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(row)
        }
        let today = HistoryDay.string(for: now, calendar: calendar)
        return order.map { day in
            let rows = byDay[day] ?? []
            return HistoryActionGroup(
                day: day,
                title: dayTitle(day: day, date: rows.first?.entry.time ?? now, today: today, calendar: calendar, locale: locale),
                rows: rows
            )
        }
    }

    /// Every header carries its date in one format: "Today, December 11",
    /// "Yesterday, December 10", "Monday, November 30". The year is added when it is not
    /// this year.
    private static func dayTitle(day: String, date: Date, today: String, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        let sameYear = day.prefix(4) == today.prefix(4)
        func text(_ template: String) -> String {
            formatter.setLocalizedDateFormatFromTemplate(template + (sameYear ? "" : "y"))
            return formatter.string(from: date)
        }
        if day == today { return "Today, " + text("dMMMM") }
        if let dayNumber = HistoryDay.number(of: day), let todayNumber = HistoryDay.number(of: today),
            todayNumber - dayNumber == 1
        {
            return "Yesterday, " + text("dMMMM")
        }
        return text("EEEEdMMMM")
    }

    // MARK: Words

    /// `path` with the home folder shortened to `~`.
    public static func displayPath(_ path: String, home: String) -> String {
        var home = home
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        guard !home.isEmpty, home != "/" else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// What happened, in a few words: "Moved to Trash", "Deleted", "Put back".
    public static func statusText(_ row: HistoryActionRow) -> String {
        switch row.entry.result {
        case .refused:
            return "Refused by the safety check"
        case .failed:
            switch row.kind {
            case .trashed: return "Could not be moved to the Trash"
            case .deleted: return "Could not be deleted"
            case .command: return "Cleanup command failed"
            case .restored: return "Could not be put back"
            }
        case .done, .planned:
            switch row.kind {
            case .trashed: return "Moved to Trash"
            case .deleted: return "Deleted for good"
            case .command: return "Cleaned by its own tool"
            case .restored: return "Put back"
            }
        }
    }

    /// What became of a trashed item since, nil when there is nothing to add.
    public static func restoreNote(_ row: HistoryActionRow) -> String? {
        switch row.restore {
        case .notApplicable, .available: nil
        case .restored: "Put back since"
        case .goneFromTrash: "No longer in the Trash"
        }
    }

    /// Why an action was refused or failed, nil when it went through.
    public static func problemText(_ row: HistoryActionRow) -> String? {
        guard row.entry.result == .refused || row.entry.result == .failed else { return nil }
        let text = row.entry.detail ?? row.entry.reason
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    /// Asked before an item is put back.
    public static func restoreQuestion(_ row: HistoryActionRow) -> String {
        "It moves from the Trash back to \(row.target). Nothing that exists there is overwritten."
    }

    /// Why a restore did not happen, in plain words. `target` is the path as shown in the row.
    public static func restoreFailureText(_ error: TrashRestoreError, target: String) -> String {
        switch error {
        case .notRestorable:
            "This item cannot be put back. It was put back already, or it never reached the Trash."
        case .trashedItemMissing:
            "The item was not found in the Trash. The Trash may have been emptied, or Fluff cannot read the Trash without Full Disk Access."
        case .trashedItemChanged:
            "The item at that place in the Trash is not the one that was moved there, so it was left alone."
        case .destinationExists:
            "Something already exists at \(target). Nothing is overwritten. Move or rename what is there, then try again."
        case .moveFailed(let message):
            "The item could not be moved back (\(message)). It is still in the Trash."
        case .logUnavailable:
            "The action log cannot be written, so nothing was moved. The item is still in the Trash."
        }
    }

    /// The whole row as one sentence for VoiceOver.
    public static func accessibilityLabel(_ row: HistoryActionRow) -> String {
        var parts = [row.title, statusText(row)]
        if !row.target.isEmpty { parts.append(row.target) }
        if row.entry.result == .done {
            parts.append(ByteFormat.string(row.bytes))
        } else if row.bytes > 0 {
            parts.append("\(ByteFormat.string(row.bytes)) not removed")
        }
        if let note = restoreNote(row) { parts.append(note) }
        if let problem = problemText(row) { parts.append(problem) }
        return parts.joined(separator: ", ")
    }

    // MARK: Trash

    /// Looks at the recorded Trash location of a trash line. Reads only, follows no symlink.
    public static func trashPresence(of entry: ActionLogEntry) -> HistoryTrashPresence {
        guard let trashPath = entry.trashPath else { return .missing }
        var info = stat()
        if lstat(trashPath, &info) == 0 {
            if let inode = entry.inode, inode != UInt64(info.st_ino) { return .missing }
            return .present
        }
        return errno == ENOENT || errno == ENOTDIR ? .missing : .unknown
    }
}
