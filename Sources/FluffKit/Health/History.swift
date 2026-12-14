import Foundation

/// One day of history: free bytes on the boot volume and bytes per rule id.
public struct HistorySample: Sendable, Codable, Equatable {
    /// Local calendar day, `yyyy-MM-dd`.
    public let day: String
    public let free: Int64
    /// Bytes per rule id or folder path, from the last scan that day. Empty when no scan ran.
    public let rules: [String: Int64]

    public init(day: String, free: Int64, rules: [String: Int64] = [:]) {
        self.day = day
        self.free = free
        self.rules = rules
    }

    /// Days since 1970-01-01 for the `day` string, nil when it does not parse.
    public var dayNumber: Int? { HistoryDay.number(of: day) }
}

/// Day strings and day arithmetic, independent of time zone once the string exists.
public enum HistoryDay {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// The `yyyy-MM-dd` string for `date` in `calendar` (the user's local day by default).
    public static func string(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Days since 1970-01-01 for a `yyyy-MM-dd` string.
    public static func number(of day: String) -> Int? {
        let parts = day.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
            (1...12).contains(m), (1...31).contains(d),
            let date = utc.date(from: DateComponents(year: y, month: m, day: d)),
            utc.component(.day, from: date) == d
        else { return nil }
        return Int((date.timeIntervalSince1970 / 86_400).rounded())
    }
}

/// `history.jsonl`: append only, one JSON object per line.
///
/// Several lines may exist for the same day (a free space sample from the report, then
/// rule bytes from a scan). Reading merges them into one sample per day: the last free
/// value wins and rule bytes are merged with later values winning. Lines that do not
/// decode, including a truncated last line, are skipped.
public struct HistoryStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `~/Library/Application Support/Fluff/history.jsonl`.
    public static func defaultFileURL(fileManager: FileManager = .default) throws -> URL {
        let support = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return support.appendingPathComponent("Fluff", isDirectory: true)
            .appendingPathComponent("history.jsonl")
    }

    /// One sample per day, oldest first. A missing file is an empty history.
    public func load() throws -> [HistorySample] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        return Self.decode(data)
    }

    /// Parses file contents, skipping lines that do not decode.
    public static func decode(_ data: Data) -> [HistorySample] {
        let decoder = JSONDecoder()
        var byDay: [String: HistorySample] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let sample = try? decoder.decode(HistorySample.self, from: Data(line)),
                sample.dayNumber != nil
            else { continue }
            if let earlier = byDay[sample.day] {
                byDay[sample.day] = HistorySample(
                    day: sample.day,
                    free: sample.free,
                    rules: earlier.rules.merging(sample.rules) { _, new in new }
                )
            } else {
                byDay[sample.day] = sample
            }
        }
        return byDay.values.sorted { ($0.dayNumber ?? 0) < ($1.dayNumber ?? 0) }
    }

    /// Appends one line. Starts a new line first when the file does not end with one,
    /// so a truncated last line cannot swallow the new sample.
    public func append(_ sample: HistorySample) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var line = try encoder.encode(sample)
        line.append(UInt8(ascii: "\n"))

        if !fileManager.fileExists(atPath: fileURL.path) {
            try line.write(to: fileURL, options: .atomic)
            return
        }
        let handle = try FileHandle(forUpdating: fileURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            let last = try handle.read(upToCount: 1)
            if last != Data([UInt8(ascii: "\n")]) {
                line.insert(UInt8(ascii: "\n"), at: 0)
            }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: line)
    }
}
