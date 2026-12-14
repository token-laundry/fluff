import Foundation

/// What the menu bar gauge and its popover show. Built from the health report and, when a scan
/// ran, the findings. Section 10 of docs/design.md, Menu bar.
public struct MenuBarSummary: Sendable, Equatable {
    /// How alarming the gauge looks.
    public enum Level: Sendable, Equatable {
        case healthy
        case tight
        case critical
    }

    /// Used share of the volume, between 0 and 1. Fills the ring.
    public let usedFraction: Double
    public let level: Level
    /// "Healthy", "Tight", "Critical", or "Back up now" when the disk reports a failing SMART status.
    public let stateTitle: String
    /// "72.0 GB free of 500 GB".
    public let freeText: String
    /// "41.0 GB safe to clean". Nil when no scan has produced findings yet.
    public let safeText: String?
    /// "Docker grew by 8.2 GB this week". Nil when nothing grew or history is too short.
    public let topGrowerText: String?

    /// - Parameter safeBytes: total of the safe findings, nil when no scan has run yet.
    public init(report: HealthReport, safeBytes: Int64?) {
        let total = max(report.total, 0)
        let free = min(max(report.free, 0), total)
        usedFraction = total > 0 ? Double(total - free) / Double(total) : 0
        if report.smart == .failing {
            level = .critical
            stateTitle = "Back up now"
        } else {
            switch report.state {
            case .healthy:
                level = .healthy
                stateTitle = "Healthy"
            case .tight:
                level = .tight
                stateTitle = "Tight"
            case .critical:
                level = .critical
                stateTitle = "Critical"
            }
        }
        freeText = OverviewSummary.freeText(free: report.free, total: report.total)
        safeText = safeBytes.map { "\(ByteFormat.string(max($0, 0))) safe to clean" }
        topGrowerText = report.topGrowers.first.map {
            "\($0.name) grew by \(ByteFormat.string($0.grownBytes)) this week"
        }
    }

    /// One sentence for VoiceOver on the menu bar item.
    public var accessibilityLabel: String {
        "Fluff. Disk state: \(stateTitle). \(freeText)."
    }
}
