import Foundation

/// `fluff large-files` and `fluff duplicates`. Both scan the whole home folder, list and
/// change nothing. The delete engine is never started.
extension CLI {
    /// What `large-files` found.
    struct LargeFilesReport {
        var files: [LargeFile]
        var minimumBytes: Int64
        var minimumAgeDays: Int?
        /// Path to the reason the guard gave, for the files it would not let go to the Trash.
        var viewOnly: [String: RefusalReason]
    }

    /// What `duplicates` found.
    struct DuplicatesReport {
        var result: DuplicateScanResult
        var minimumBytes: Int64
        var viewOnly: [String: RefusalReason]
    }

    static func largeFiles(_ options: CLIFilesOptions, environment: CLIEnvironment) async throws -> LargeFilesReport {
        let scan = try await fullScan(environment)
        let minimum = options.minimumBytes ?? LargeFiles.minimumBytes
        let all = LargeFiles.list(
            in: scan.tree, matched: scan.findings.matchedURLs, home: environment.home, now: environment.now(), minimumBytes: minimum)
        let files = LargeFiles.filtered(all, by: LargeFileFilter(minimumAgeDays: options.minimumAgeDays))
        return LargeFilesReport(
            files: files, minimumBytes: minimum, minimumAgeDays: options.minimumAgeDays,
            viewOnly: viewOnly(files.map(\.item), environment: environment))
    }

    static func duplicates(_ options: CLIFilesOptions, environment: CLIEnvironment) async throws -> DuplicatesReport {
        let scan = try await fullScan(environment)
        let minimum = options.minimumBytes ?? DuplicateFinder.minimumBytes
        let candidates = DuplicateFinder.candidates(
            in: scan.tree, matched: scan.findings.matchedURLs, home: environment.home, minimumBytes: minimum)
        let result = try await DuplicateFinder(reader: environment.duplicateReader, minimumBytes: minimum).find(candidates)
        let copies = result.groups.flatMap(\.copies).map(\.item)
        return DuplicatesReport(result: result, minimumBytes: minimum, viewOnly: viewOnly(copies, environment: environment))
    }

    private static func fullScan(_ environment: CLIEnvironment) async throws -> (tree: SizeTree, findings: [Finding]) {
        let scan = try await environment.scan(true)
        guard let tree = scan.tree else { throw CLIError("the scan returned no file tree") }
        return (tree, scan.findings)
    }

    private static func viewOnly(_ items: [Item], environment: CLIEnvironment) -> [String: RefusalReason] {
        var result: [String: RefusalReason] = [:]
        for item in items {
            if let reason = environment.manualRefusal(item) { result[item.url.path(percentEncoded: false)] = reason }
        }
        return result
    }
}

extension CLIText {
    static let viewOnlyNote =
        "View only: Fluff does not remove these files. They are in a protected folder, tracked by git, or changed since the scan."

    static func largeFiles(_ report: CLI.LargeFilesReport, home: URL) -> [String] {
        var title = "files of \(ByteFormat.string(report.minimumBytes)) and more that no rule covers"
        if let days = report.minimumAgeDays, days > 0 {
            title += ", not modified for \(count(days, "day")) or longer"
        }
        guard !report.files.isEmpty else { return ["No \(title) (full scan)."] }

        var lines = ["Your \(title) (full scan):", ""]
        var rows = [["SIZE", "AGE", "KIND", "PATH", ""]]
        rows += report.files.map { file in
            [
                ByteFormat.string(file.bytes), file.ageDays.map { count($0, "day") } ?? "unknown", file.kind.rawValue,
                abbreviate(file.url, home: home), viewOnlyMark(file.url, in: report.viewOnly),
            ]
        }
        lines += table(rows, rightAligned: [0, 1])
        lines.append("")
        let total = report.files.reduce(Int64(0)) { $0 + $1.bytes }
        lines.append("\(count(report.files.count, "file")), \(ByteFormat.string(total)). Nothing here is recommended for removal.")
        if !report.viewOnly.isEmpty { lines.append(viewOnlyNote) }
        return lines
    }

    static func duplicates(_ report: CLI.DuplicatesReport, home: URL) -> [String] {
        let title = "among your files of \(ByteFormat.string(report.minimumBytes)) and more (full scan)"
        var lines: [String] = []
        let groups = report.result.groups
        if groups.isEmpty {
            lines.append("No duplicates \(title).")
        } else {
            lines.append("Duplicates \(title):")
            for group in groups {
                lines.append("")
                lines.append(
                    "  \(group.copies.count) copies, \(ByteFormat.string(group.logicalBytes)) each, "
                        + "up to \(ByteFormat.string(group.reclaimableBytes)) to get back")
                let rows = group.copies.map { copy in
                    [day(copy.modified), abbreviate(copy.url, home: home), viewOnlyMark(copy.url, in: report.viewOnly)]
                }
                lines += table(rows).map { "  " + $0 }
            }
            lines.append("")
            lines.append(
                "\(count(groups.count, "group")), up to \(ByteFormat.string(report.result.reclaimableBytes)) to get back. "
                    + "That is an upper bound: copies that share their blocks on disk (APFS clones) free less.")
            lines.append("Nothing was changed, and nothing here is recommended for removal.")
            if !report.viewOnly.isEmpty { lines.append(viewOnlyNote) }
        }
        let skipped = report.result.skipped.count
        if skipped > 0 {
            lines.append("")
            lines.append("\(count(skipped, "file")) could not be compared and \(skipped == 1 ? "was" : "were") left out.")
        }
        return lines
    }

    private static func viewOnlyMark(_ url: URL, in viewOnly: [String: RefusalReason]) -> String {
        viewOnly[url.path(percentEncoded: false)] == nil ? "" : "view only"
    }

    /// The date in UTC, as `2026-01-31`.
    static func day(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: date)
    }
}

extension CLIJSON {
    static func largeFiles(_ report: CLI.LargeFilesReport) -> [String: Any] {
        [
            "minimumBytes": report.minimumBytes,
            "minimumAgeDays": orNull(report.minimumAgeDays),
            "totalBytes": report.files.reduce(Int64(0)) { $0 + $1.bytes },
            "files": report.files.map { file -> [String: Any] in
                let path = file.url.path(percentEncoded: false)
                return [
                    "path": path,
                    "bytes": file.bytes,
                    "modified": orNull(file.modified.map(date)),
                    "ageDays": orNull(file.ageDays),
                    "kind": file.kind.rawValue,
                    "viewOnly": report.viewOnly[path] != nil,
                    "viewOnlyReason": orNull(report.viewOnly[path]?.rawValue),
                ]
            },
        ]
    }

    /// `reclaimableBytes` is an upper bound, here and per group: clones share their blocks.
    static func duplicates(_ report: CLI.DuplicatesReport) -> [String: Any] {
        [
            "minimumBytes": report.minimumBytes,
            "reclaimableBytes": report.result.reclaimableBytes,
            "reclaimableIsUpperBound": true,
            "groups": report.result.groups.map { group -> [String: Any] in
                [
                    "sha256": group.digest,
                    "logicalBytes": group.logicalBytes,
                    "reclaimableBytes": group.reclaimableBytes,
                    "copies": group.copies.map { copy -> [String: Any] in
                        let path = copy.url.path(percentEncoded: false)
                        return [
                            "path": path,
                            "allocatedBytes": copy.allocatedBytes,
                            "logicalBytes": copy.logicalBytes,
                            "inode": copy.inode,
                            "modified": date(copy.modified),
                            "viewOnly": report.viewOnly[path] != nil,
                            "viewOnlyReason": orNull(report.viewOnly[path]?.rawValue),
                        ]
                    },
                ]
            },
            "skipped": report.result.skipped.map {
                ["path": $0.url.path(percentEncoded: false), "reason": $0.reason.rawValue] as [String: Any]
            },
        ]
    }
}
