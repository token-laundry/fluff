import Foundation

/// Capacity of a volume in bytes.
public struct VolumeCapacity: Sendable, Equatable {
    public let total: Int64
    /// `volumeAvailableCapacity`: space free right now.
    public let available: Int64
    /// `volumeAvailableCapacityForImportantUsage`: free plus what macOS can purge.
    public let availableForImportantUsage: Int64

    public init(total: Int64, available: Int64, availableForImportantUsage: Int64) {
        self.total = total
        self.available = available
        self.availableForImportantUsage = availableForImportantUsage
    }

    /// Space macOS can release by itself. Never negative.
    public var purgeable: Int64 { max(0, availableForImportantUsage - available) }
}

/// Reads volume capacity. Injected so tests do not depend on the machine.
public protocol VolumeCapacityReading: Sendable {
    func capacity(of volume: URL) throws -> VolumeCapacity
}

public enum VolumeInfoError: Error, Equatable {
    case missingValue(String)
}

/// Reads capacity through `URLResourceValues`.
public struct VolumeInfo: VolumeCapacityReading {
    public init() {}

    public func capacity(of volume: URL) throws -> VolumeCapacity {
        let values = try volume.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ])
        guard let total = values.volumeTotalCapacity else {
            throw VolumeInfoError.missingValue("volumeTotalCapacity")
        }
        guard let available = values.volumeAvailableCapacity else {
            throw VolumeInfoError.missingValue("volumeAvailableCapacity")
        }
        let important = values.volumeAvailableCapacityForImportantUsage ?? Int64(available)
        return VolumeCapacity(
            total: Int64(total),
            available: Int64(available),
            availableForImportantUsage: important
        )
    }
}

/// State thresholds from section 6 of docs/design.md.
public enum HealthThresholds {
    public static let gigabyte: Int64 = 1_000_000_000

    /// Healthy: free >= 20% and >= 50 GB.
    /// Tight: free < 20% or < 50 GB.
    /// Critical: free < 10% or < 20 GB.
    public static func state(free: Int64, total: Int64) -> HealthState {
        guard total > 0 else { return .critical }
        let free = max(0, free)
        // Integer math: free < p% of total  <=>  free * 100 < total * p.
        let percentTimes100 = free.multipliedReportingOverflow(by: 100)
        func below(_ percent: Int64) -> Bool {
            if percentTimes100.overflow { return false }
            return percentTimes100.partialValue < total * percent
        }
        if below(10) || free < 20 * gigabyte { return .critical }
        if below(20) || free < 50 * gigabyte { return .tight }
        return .healthy
    }
}
