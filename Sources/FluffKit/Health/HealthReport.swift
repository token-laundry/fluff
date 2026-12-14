import Foundation

/// Disk state derived from free space. Thresholds are in section 6 of docs/design.md.
public enum HealthState: String, Sendable, Codable, CaseIterable {
    case healthy
    case tight
    case critical
}

/// What the internal disk reports about itself.
public enum SmartStatus: String, Sendable, Codable, CaseIterable {
    case verified
    case failing
    /// The disk or its connection does not report SMART status.
    case unsupported
}

/// A rule or folder that grew over the comparison period.
public struct Grower: Sendable, Codable, Equatable, Identifiable {
    /// Rule id or path.
    public let id: String
    public let name: String
    public let grownBytes: Int64

    public init(id: String, name: String, grownBytes: Int64) {
        self.id = id
        self.name = name
        self.grownBytes = grownBytes
    }
}

/// Everything the Overview and the menu bar show about the boot volume.
public struct HealthReport: Sendable, Codable, Equatable {
    public let state: HealthState
    public let total: Int64
    public let free: Int64
    /// Space macOS can release by itself when needed.
    public let purgeable: Int64
    /// Days until the disk is full at the current pace. Nil when the trend is flat,
    /// rising, or there is too little history.
    public let forecastDays: Int?
    public let smart: SmartStatus
    public let localSnapshotCount: Int
    /// Largest growth over the last 7 days, largest first.
    public let topGrowers: [Grower]
    /// What grew over the last 30 days of history, with how steadily. Empty with too little history.
    public let trends: [GrowthTrend]

    public init(
        state: HealthState,
        total: Int64,
        free: Int64,
        purgeable: Int64,
        forecastDays: Int?,
        smart: SmartStatus,
        localSnapshotCount: Int,
        topGrowers: [Grower],
        trends: [GrowthTrend] = []
    ) {
        self.trends = trends
        self.state = state
        self.total = total
        self.free = free
        self.purgeable = purgeable
        self.forecastDays = forecastDays
        self.smart = smart
        self.localSnapshotCount = localSnapshotCount
        self.topGrowers = topGrowers
    }
}

/// Produces the health report for the boot volume.
public protocol HealthReporting: Sendable {
    func report() async throws -> HealthReport
}
