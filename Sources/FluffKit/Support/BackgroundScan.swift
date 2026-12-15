import Foundation

/// When the background work runs. Pure, so the timing is testable without a clock.
public enum BackgroundScanSchedule {
    /// Seconds between two background checks of the disk state.
    public static let checkInterval: TimeInterval = 15 * 60
    /// Seconds to wait after a quick scan that did not finish before trying again.
    public static let retryInterval: TimeInterval = 60 * 60

    /// Whether the daily quick scan should run now.
    ///
    /// It runs once per local calendar day. After an attempt that did not finish it waits
    /// `retryInterval`. Timestamps in the future (the clock was set back) count as missing.
    public static func isQuickScanDue(
        lastSuccess: Date?,
        lastAttempt: Date?,
        now: Date,
        calendar: Calendar = .current
    ) -> Bool {
        if let lastSuccess, lastSuccess <= now, calendar.isDate(lastSuccess, inSameDayAs: now) {
            return false
        }
        if let lastAttempt, lastAttempt <= now, now.timeIntervalSince(lastAttempt) < retryInterval {
            return false
        }
        return true
    }
}

/// What the background work remembers between launches. Stored as `background.json`.
public struct BackgroundScanState: Sendable, Codable, Equatable {
    /// When the last quick scan finished and was written to the history.
    public var lastQuickScan: Date?
    /// When the last quick scan started, finished or not.
    public var lastQuickScanAttempt: Date?
    public var notifications: NotificationMemory
    /// When the version check last asked, answered or not. Nil while the check is off.
    public var lastVersionCheck: Date?
    /// The last version check got no usable answer, so the next one comes sooner.
    public var versionCheckFailed: Bool
    /// The newest released version the check saw, so the notice survives a relaunch.
    public var latestVersion: String?

    public init(
        lastQuickScan: Date? = nil,
        lastQuickScanAttempt: Date? = nil,
        notifications: NotificationMemory = NotificationMemory(),
        lastVersionCheck: Date? = nil,
        versionCheckFailed: Bool = false,
        latestVersion: String? = nil
    ) {
        self.lastQuickScan = lastQuickScan
        self.lastQuickScanAttempt = lastQuickScanAttempt
        self.notifications = notifications
        self.lastVersionCheck = lastVersionCheck
        self.versionCheckFailed = versionCheckFailed
        self.latestVersion = latestVersion
    }

    private enum CodingKeys: String, CodingKey {
        case lastQuickScan, lastQuickScanAttempt, notifications, lastVersionCheck, versionCheckFailed, latestVersion
    }

    /// Missing keys fall back to an empty state, so a file from another version still loads.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastQuickScan = (try? container.decodeIfPresent(Date.self, forKey: .lastQuickScan)) ?? nil
        lastQuickScanAttempt = (try? container.decodeIfPresent(Date.self, forKey: .lastQuickScanAttempt)) ?? nil
        notifications =
            (try? container.decodeIfPresent(NotificationMemory.self, forKey: .notifications)) ?? NotificationMemory()
        lastVersionCheck = (try? container.decodeIfPresent(Date.self, forKey: .lastVersionCheck)) ?? nil
        versionCheckFailed = (try? container.decodeIfPresent(Bool.self, forKey: .versionCheckFailed)) ?? false
        latestVersion = (try? container.decodeIfPresent(String.self, forKey: .latestVersion)) ?? nil
    }
}

/// Reads and writes `BackgroundScanState` as JSON at a given location.
public struct BackgroundScanStateStore: Sendable {
    /// The state file. Tests pass a file inside a temporary directory.
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `~/Library/Application Support/Fluff/background.json`, next to `settings.json`.
    public static var defaultFileURL: URL {
        SettingsStore.defaultFileURL.deletingLastPathComponent()
            .appendingPathComponent("background.json", isDirectory: false)
    }

    /// The stored state. A missing or unreadable file is an empty state: the worst case is one
    /// extra quick scan, and the first check after it only records the disk state.
    public func load() -> BackgroundScanState {
        guard let data = try? Data(contentsOf: fileURL),
            let state = try? Self.decoder.decode(BackgroundScanState.self, from: data)
        else { return BackgroundScanState() }
        return state
    }

    /// Writes the state atomically, creating the parent directory when needed.
    public func save(_ state: BackgroundScanState) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(state).write(to: fileURL, options: .atomic)
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// The daily quick scan: sizes the places the rules look at, matches the rules and hands the
/// bytes per rule to `record`, which appends them to the history. It only reads from disk.
public struct BackgroundQuickScan: Sendable {
    private let scanner: any Scanning
    private let matcher: any RuleMatching
    private let record: @Sendable ([String: Int64]) throws -> Void

    /// - Parameter record: receives bytes per rule id after a finished scan,
    ///   for example `HealthReporter.recordScan(ruleBytes:)`.
    public init(
        scanner: any Scanning,
        matcher: any RuleMatching,
        record: @escaping @Sendable ([String: Int64]) throws -> Void
    ) {
        self.scanner = scanner
        self.matcher = matcher
        self.record = record
    }

    /// Scans `roots` below `home` and returns the findings, or nil when the scan was cancelled
    /// before it finished. Nothing is recorded in that case.
    public func run(home: URL, roots: [URL]) async throws -> [Finding]? {
        var finished: SizeTree?
        for await event in scanner.scan(home, mode: .quick(roots: roots)) {
            if case .finished(let tree) = event { finished = tree }
        }
        guard let tree = finished, !Task.isCancelled else { return nil }
        let findings = try await matcher.findings(in: tree)
        try record(Self.ruleBytes(findings))
        return findings
    }

    /// Directories a quick scan reads for `rules`: for each `paths` rule, the part of every
    /// pattern before its first glob. Patterns that start with a glob are left out, because
    /// their fixed part is the whole home folder. The rule engine sizes those on its own.
    public static func quickRoots(rules: [Rule], home: URL) -> [URL] {
        var seen = Set<String>()
        var roots: [URL] = []
        for rule in rules where rule.detect.kind == .paths {
            for text in rule.detect.paths ?? [] {
                guard let pattern = PathPattern(text) else { continue }
                let fixed = pattern.components.prefix { !PathPattern.isGlob($0) }
                guard !fixed.isEmpty else { continue }
                let url = fixed.reduce(home) { $0.appendingPathComponent($1) }
                if seen.insert(url.path).inserted { roots.append(url) }
            }
        }
        return roots
    }

    /// Bytes per rule id for the history. Negative sizes count as zero.
    public static func ruleBytes(_ findings: [Finding]) -> [String: Int64] {
        var bytes: [String: Int64] = [:]
        for finding in findings {
            bytes[finding.rule.id, default: 0] += max(finding.bytes, 0)
        }
        return bytes
    }
}
