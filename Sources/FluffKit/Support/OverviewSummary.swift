import Foundation

/// How the boot volume splits up for the usage bar on the Overview. The four parts add up to
/// `total`. Safe and review are parts of the used space, never of the free space.
public struct UsageSegments: Sendable, Equatable {
    public let total: Int64
    /// Used space that no safe or review finding covers.
    public let otherUsed: Int64
    /// Used space that safe findings cover.
    public let safe: Int64
    /// Used space that review findings cover.
    public let review: Int64
    public let free: Int64

    public init(total: Int64, otherUsed: Int64, safe: Int64, review: Int64, free: Int64) {
        self.total = total
        self.otherUsed = otherUsed
        self.safe = safe
        self.review = review
        self.free = free
    }

    public var used: Int64 { otherUsed + safe + review }

    /// Share of `total` for a part, between 0 and 1.
    public func fraction(_ bytes: Int64) -> Double {
        guard total > 0 else { return 0 }
        return min(max(Double(bytes) / Double(total), 0), 1)
    }
}

/// Reclaimable bytes per tier for the two Overview cards.
public struct TierTotals: Sendable, Equatable {
    public let safe: Int64
    public let review: Int64
    public let safeCount: Int
    public let reviewCount: Int

    public init(safe: Int64, review: Int64, safeCount: Int, reviewCount: Int) {
        self.safe = safe
        self.review = review
        self.safeCount = safeCount
        self.reviewCount = reviewCount
    }
}

/// The groups of the "Where it goes" bar. Rule categories are folded into fewer groups so the
/// bar stays readable. `other` is everything in the scan that no rule matched.
public enum OverviewCategory: String, Sendable, CaseIterable {
    case apps
    case developer
    case ai
    case containers
    case system
    case other

    public var title: String {
        switch self {
        case .apps: "Apps"
        case .developer: "Developer"
        case .ai: "AI"
        case .containers: "Containers"
        case .system: "System"
        case .other: "Other"
        }
    }

    public init(_ category: RuleCategory) {
        switch category {
        case .apps, .browsers, .design: self = .apps
        case .languages, .appleDev, .packageManagers, .cloud: self = .developer
        case .ai: self = .ai
        case .containers: self = .containers
        case .system, .leftovers: self = .system
        }
    }
}

/// One part of the "Where it goes" bar.
public struct CategoryShare: Sendable, Equatable, Identifiable {
    public var id: OverviewCategory { category }
    public let category: OverviewCategory
    public let bytes: Int64

    public init(category: OverviewCategory, bytes: Int64) {
        self.category = category
        self.bytes = bytes
    }
}

/// Pure calculations behind the Overview screen.
public enum OverviewSummary {
    /// Splits the volume into other used, safe, review and free. Free is clamped to the volume.
    /// When the findings add up to more than the used space (they are estimates, and a command
    /// based finding can count space outside the volume), safe is kept first and review is
    /// trimmed, so the bar never claims more than is used.
    public static func usageSegments(total: Int64, free: Int64, safe: Int64, review: Int64) -> UsageSegments {
        let total = max(total, 0)
        let free = min(max(free, 0), total)
        let used = total - free
        let safePart = min(max(safe, 0), used)
        let reviewPart = min(max(review, 0), used - safePart)
        return UsageSegments(
            total: total,
            otherUsed: used - safePart - reviewPart,
            safe: safePart,
            review: reviewPart,
            free: free
        )
    }

    /// Bytes and counts of safe and review findings. Manual findings are never recommended,
    /// so they are not counted.
    public static func tierTotals(_ findings: [Finding]) -> TierTotals {
        var safe: Int64 = 0
        var review: Int64 = 0
        var safeCount = 0
        var reviewCount = 0
        for finding in findings {
            switch finding.rule.tier {
            case .safe:
                safe += max(finding.bytes, 0)
                safeCount += 1
            case .review:
                review += max(finding.bytes, 0)
                reviewCount += 1
            case .manual:
                break
            }
        }
        return TierTotals(safe: safe, review: review, safeCount: safeCount, reviewCount: reviewCount)
    }

    /// Bytes per Overview group, in `OverviewCategory` order, groups without bytes left out.
    /// `other` is the scanned total minus everything matched, never below zero.
    public static func categoryShares(findings: [Finding], scannedBytes: Int64) -> [CategoryShare] {
        var bytes: [OverviewCategory: Int64] = [:]
        var matched: Int64 = 0
        for finding in findings {
            let value = max(finding.bytes, 0)
            bytes[OverviewCategory(finding.rule.category), default: 0] += value
            matched += value
        }
        bytes[.other] = max(scannedBytes - matched, 0)
        return OverviewCategory.allCases.compactMap { category in
            guard let value = bytes[category], value > 0 else { return nil }
            return CategoryShare(category: category, bytes: value)
        }
    }

    /// "Full in about 24 days at this pace". Nil when there is no forecast.
    public static func forecastText(days: Int?) -> String? {
        guard let days else { return nil }
        switch days {
        case ..<1: return "Full within a day at this pace"
        case 1: return "Full in about 1 day at this pace"
        default: return "Full in about \(days) days at this pace"
        }
    }

    /// "72.0 GB free of 500 GB".
    public static func freeText(free: Int64, total: Int64) -> String {
        "\(ByteFormat.string(free)) free of \(ByteFormat.string(total))"
    }

    /// The usage bar as one sentence for VoiceOver. Mentions safe and review only when the
    /// findings are known.
    public static func usageDescription(_ segments: UsageSegments, findingsKnown: Bool) -> String {
        var text = "\(ByteFormat.string(segments.used)) used"
        if findingsKnown {
            text += ", of which \(ByteFormat.string(segments.safe)) is safe to clean"
            text += " and \(ByteFormat.string(segments.review)) needs review"
        }
        text += ". \(freeText(free: segments.free, total: segments.total))."
        return text
    }
}
