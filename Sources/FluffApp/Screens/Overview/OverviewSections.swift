import FluffKit
import SwiftUI

// Parts of the Overview screen. Each takes plain values so it can be previewed on its own.

/// Whether reclaimable totals can be shown, and if not, why.
enum ReclaimStatus: Equatable {
    case known(TierTotals)
    case noScanner
    case notScanned
    case scanning
    case scanFailed(String)
    case noRules

    @MainActor
    init(model: AppModel) {
        switch model.scanState {
        case .unavailable: self = .noScanner
        case .idle: self = .notScanned
        case .scanning: self = .scanning
        case .failed(let message): self = .scanFailed(message)
        case .finished:
            self = model.services.matcher == nil ? .noRules : .known(OverviewSummary.tierTotals(model.reclaimableFindings))
        }
    }

    var totals: TierTotals? {
        if case .known(let totals) = self { return totals }
        return nil
    }

    /// Why the cards have no totals. Nil when they do.
    var cardReason: String? {
        switch self {
        case .known: nil
        case .noScanner: "Scanning is not available in this build yet."
        case .notScanned: "Scan to find out."
        case .scanning: "Scanning."
        case .scanFailed(let message): "The scan failed. \(message)"
        case .noRules: "Cleanup rules are not available in this build yet."
        }
    }

    /// Why the category bar is empty. Nil when it can be drawn.
    var categoryReason: String? {
        self == .notScanned ? "Scan to see where the space goes." : cardReason
    }
}

extension HealthState {
    var title: String {
        switch self {
        case .healthy: "Healthy"
        case .tight: "Tight"
        case .critical: "Critical"
        }
    }

    var color: Color { tone.color }

    var tone: BadgeTone {
        switch self {
        case .healthy: .green
        case .tight: .orange
        case .critical: .red
        }
    }
}

extension OverviewCategory {
    /// Category colors stay clear of the tier colors, so the two bars do not read as one.
    var color: Color {
        switch self {
        case .apps: .blue
        case .developer: .purple
        case .ai: .teal
        case .containers: .indigo
        case .system: .brown
        case .other: .gray
        }
    }
}

/// Used space that no finding covers. Neutral, so safe and review stand out.
let usedOtherColor = Color.secondary.opacity(0.55)

/// Small capsule with the disk state, next to the volume name.
struct HealthStateBadge: View {
    let title: String
    let tone: BadgeTone

    var body: some View {
        Text(title)
            .font(.callout.weight(.semibold))
            .foregroundStyle(tone.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(tone.fill, in: Capsule())
            .fixedSize()
            .accessibilityLabel("Disk state: \(title)")
    }
}

/// Banner for a disk that reports a failing SMART status. Overrides the free space state.
struct SmartFailingBanner: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Back up now")
                    .font(.headline)
                Text("The internal disk reports a failing SMART status. A failing disk can stop working without more warning. Make a backup before cleaning anything.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.yellow.opacity(0.5)))
        .accessibilityElement(children: .combine)
    }
}

/// The usage bar with used, safe to clean, needs review and free space, and its legend.
struct UsageSection: View {
    let segments: UsageSegments
    let findingsKnown: Bool
    let forecast: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SegmentedBar(segments: barSegments, total: segments.total, height: 14)
                .accessibilityElement()
                .accessibilityLabel("Disk usage")
                .accessibilityValue(OverviewSummary.usageDescription(segments, findingsKnown: findingsKnown))

            HStack(alignment: .firstTextBaseline) {
                Text(OverviewSummary.freeText(free: segments.free, total: segments.total))
                    .font(.title3)
                    .monospacedDigit()
                Spacer()
                if let forecast {
                    Text(forecast)
                        .foregroundStyle(.secondary)
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    ForEach(legend) { BarLegendItem(color: $0.color, title: $0.title, bytes: $0.bytes) }
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(Array(stride(from: 0, to: legend.count, by: 2)), id: \.self) { start in
                        GridRow {
                            ForEach(legend[start..<min(start + 2, legend.count)]) {
                                BarLegendItem(color: $0.color, title: $0.title, bytes: $0.bytes)
                            }
                        }
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }

    private var legend: [LegendEntry] {
        var items = [LegendEntry(id: "used", color: usedOtherColor, title: findingsKnown ? "Other used" : "Used", bytes: segments.otherUsed)]
        if findingsKnown {
            items.append(LegendEntry(id: "safe", color: Tier.safe.color, title: "Safe to clean", bytes: segments.safe))
            items.append(LegendEntry(id: "review", color: Tier.review.color, title: "Needs review", bytes: segments.review))
        }
        items.append(LegendEntry(id: "free", color: Color.secondary.opacity(0.2), title: "Free", bytes: segments.free))
        return items
    }

    private var barSegments: [BarSegment] {
        [
            BarSegment(id: "used", bytes: segments.otherUsed, color: usedOtherColor),
            BarSegment(id: "safe", bytes: segments.safe, color: Tier.safe.color),
            BarSegment(id: "review", bytes: segments.review, color: Tier.review.color),
        ]
    }
}

/// One entry in a bar legend.
struct LegendEntry: Identifiable {
    let id: String
    let color: Color
    let title: String
    let bytes: Int64
}

/// One of the two "You can get back" cards.
struct ReclaimCard: View {
    let tier: Tier
    let bytes: Int64?
    let count: Int
    let unavailableReason: String?
    let buttonTitle: String
    let open: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    if let bytes {
                        ByteText(bytes: bytes)
                            .font(.title.weight(.semibold))
                    } else {
                        Text("Not known yet")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    TierBadge(tier: tier)
                }
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(buttonTitle, action: open)
                    .disabled(bytes == nil || count == 0)
                    .accessibilityHint("Opens Clean up showing \(tier.title.lowercased()) items")
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tier.title) total")
    }

    private var detail: String {
        if let unavailableReason { return unavailableReason }
        switch (tier, count) {
        case (_, 0): return "Nothing found in this tier."
        case (.safe, _): return count == 1 ? "1 item that comes back by itself." : "\(count) items that come back by themselves."
        case (.review, _): return count == 1 ? "1 item that comes back at a cost." : "\(count) items that come back at a cost."
        case (.manual, _): return ""
        }
    }
}

/// Stands in for the two cards while there are no totals: says why and offers the scan.
struct ReclaimPrompt: View {
    @Environment(AppModel.self) private var model
    let status: ReclaimStatus

    var body: some View {
        GroupBox {
            HStack(alignment: .center, spacing: 14) {
                if status == .scanning {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: symbol)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if status == .scanning {
                    Button("Stop") { model.cancelScan() }
                        .help("Stop the scan")
                } else if model.canScan {
                    Button(retry ? "Scan again" : "Scan now", systemImage: "arrow.clockwise") { model.startScan() }
                        .buttonStyle(.borderedProminent)
                        .fixedSize()
                        .help("Scan the home folder. It only reads.")
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    private var retry: Bool {
        if case .scanFailed = status { return true }
        return false
    }

    private var symbol: String {
        switch status {
        case .scanFailed: "exclamationmark.triangle"
        case .noScanner, .noRules: "clock"
        default: "magnifyingglass"
        }
    }

    private var title: String {
        switch status {
        case .known: ""
        case .notScanned: "Scan to see what can go"
        case .scanning: "Scanning"
        case .scanFailed: "The scan failed"
        case .noScanner, .noRules: "Not available yet"
        }
    }

    private var detail: String {
        switch status {
        case .known: ""
        case .notScanned: "A scan measures the home folder and lists what is safe to clean and what needs a look. It only reads."
        case .scanning: "Totals appear here when the scan is done."
        case .scanFailed(let message): message
        case .noScanner: "Scanning is not available in this build yet."
        case .noRules: "Cleanup rules are not available in this build yet."
        }
    }
}

/// "Grew most this week": rule categories and folders with their growth.
struct GrowersSection: View {
    let growers: [Grower]

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.titleSpacing) {
            SectionTitle("Grew most this week")
            if growers.isEmpty {
                Text("Nothing to show yet. Growth needs scans on at least two different days.")
                    .foregroundStyle(.secondary)
            } else {
                let largest = growers.map(\.grownBytes).max() ?? 0
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(growers.prefix(5)) { grower in
                        GridRow {
                            Text(grower.name)
                                .lineLimit(1)
                            ByteText(bytes: grower.grownBytes, signed: true)
                                .gridColumnAlignment(.trailing)
                            // Takes the rest of the row, so the bars use the width the section has.
                            SizeBar(value: grower.grownBytes, total: largest, tint: .accentColor, height: 6)
                                .frame(minWidth: 80, maxWidth: .infinity)
                                .accessibilityHidden(true)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(grower.name), grew \(ByteFormat.string(grower.grownBytes))")
                    }
                }
            }
        }
    }
}

/// "Over the last month": what kept growing, and whether it grows as a habit.
struct TrendsSection: View {
    let trends: [GrowthTrend]

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.titleSpacing) {
            SectionTitle("Over the last month")
            VStack(alignment: .leading, spacing: 8) {
                ForEach(trends.prefix(4)) { trend in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: trend.isSteady ? "arrow.up.right.circle.fill" : "arrow.up.right.circle")
                            .foregroundStyle(trend.isSteady ? AnyShapeStyle(Tier.review.color) : AnyShapeStyle(.secondary))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(trend.name).lineLimit(1)
                            Text(GrowthText.note(trend))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// "Largest outside the rules": where the rest of the space went, with a way to look at it.
struct UncoveredSection: View {
    let items: [UncoveredItem]
    let home: URL
    let onOpen: (UncoveredItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.titleSpacing) {
            SectionTitle("Largest outside the rules")
            let largest = items.map(\.bytes).max() ?? 0
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items) { item in
                    Button { onOpen(item) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.isDirectory ? "folder" : "doc")
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.url.lastPathComponent).lineLimit(1)
                                Text(place(of: item))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                            Spacer(minLength: 8)
                            SizeBar(value: item.bytes, total: largest, tint: .secondary, height: 6)
                                .frame(width: 90)
                                .accessibilityHidden(true)
                            ByteText(bytes: item.bytes)
                                .frame(minWidth: 64, alignment: .trailing)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.url.lastPathComponent), \(ByteFormat.string(item.bytes)), in \(place(of: item))")
                    .accessibilityHint("Shows it in Explore")
                }
            }
            Text("No rule says anything about these. Open one in Explore to see what it holds.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The folder the item is in, with the home folder written as `~`.
    private func place(of item: UncoveredItem) -> String {
        let parent = item.url.deletingLastPathComponent().standardizedFileURL.path
        let root = home.standardizedFileURL.path
        if parent == root { return "~" }
        return parent.hasPrefix(root + "/") ? "~" + parent.dropFirst(root.count) : parent
    }
}

/// "Where it goes": the last scan split by rule category, with everything else as Other.
struct CategorySection: View {
    let shares: [CategoryShare]?
    let unavailableReason: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.titleSpacing) {
            SectionTitle("Where it goes")
            if let shares, !shares.isEmpty {
                let total = shares.reduce(Int64(0)) { $0 + $1.bytes }
                SegmentedBar(
                    segments: shares.map { BarSegment(id: $0.category.rawValue, bytes: $0.bytes, color: $0.category.color) },
                    total: total
                )
                .accessibilityElement()
                .accessibilityLabel("Space by category")
                .accessibilityValue(
                    shares.map { "\($0.category.title) \(ByteFormat.string($0.bytes))" }.joined(separator: ", ")
                )
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(shares) { share in
                        BarLegendItem(color: share.category.color, title: share.category.title, bytes: share.bytes)
                    }
                }
                .accessibilityHidden(true)
                Text("Scanned folder by rule category. Other is everything no rule matched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(unavailableReason ?? "Nothing scanned.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Physical disk status and the space macOS manages by itself.
struct DiskDetailsSection: View {
    let report: HealthReport

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(smartText, systemImage: smartSymbol)
            if report.purgeable > 0 {
                Label(
                    "\(ByteFormat.string(report.purgeable)) purgeable. macOS frees it by itself when space runs low.",
                    systemImage: "arrow.3.trianglepath"
                )
            }
            if report.localSnapshotCount > 0 {
                Label(
                    report.localSnapshotCount == 1
                        ? "1 local Time Machine snapshot."
                        : "\(report.localSnapshotCount) local Time Machine snapshots.",
                    systemImage: "clock.arrow.circlepath"
                )
            }
        }
        .foregroundStyle(.secondary)
    }

    private var smartText: String {
        switch report.smart {
        case .verified: "Physical disk: SMART status verified."
        case .failing: "Physical disk: SMART status failing."
        case .unsupported: "Physical disk: SMART status not reported by this disk."
        }
    }

    private var smartSymbol: String {
        switch report.smart {
        case .verified: "checkmark.circle"
        case .failing: "exclamationmark.triangle"
        case .unsupported: "questionmark.circle"
        }
    }
}

/// Scan button, progress while a scan runs, and when the last scan finished.
struct ScanStatusSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            if model.isScanning {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text(progressText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Stop") { model.cancelScan() }
                    .help("Stop the scan")
            } else {
                Button("Scan") { model.startScan() }
                    .disabled(!model.canScan)
                    .help(model.canScan ? "Scan the home folder" : "Scanning is not available in this build yet")
                Text(lastScanText)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var progressText: String {
        if case .scanning(let progress?) = model.scanState {
            let items = progress.entriesSeen.formatted()
            return "Scanning. \(items) items, \(ByteFormat.string(progress.bytesSeen)) counted."
        }
        return "Scanning."
    }

    private var lastScanText: String {
        if let tree = model.tree {
            return "Last scan \(tree.scannedAt.formatted(.relative(presentation: .named)))."
        }
        return "No scan yet."
    }
}
