import Charts
import FluffKit
import SwiftUI

/// Height of both History charts. The width follows the window.
private let historyChartHeight: CGFloat = 220

/// Free space per day as a line, with the Tight threshold as a dashed rule.
struct HistoryFreeChart: View {
    let points: [HistoryFreePoint]
    /// Nil when the disk size is not known, then no line is drawn.
    let tightThreshold: Int64?
    /// The point under the pointer. Its day and value are drawn on the chart.
    @State private var hovered: HistoryFreePoint?

    /// - Parameter hovering: A day to show as hovered from the start, for previews.
    init(points: [HistoryFreePoint], tightThreshold: Int64?, hovering: String? = nil) {
        self.points = points
        self.tightThreshold = tightThreshold
        _hovered = State(initialValue: points.first { $0.day == hovering })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if points.isEmpty {
                HistoryEmptyNote(
                    symbol: "chart.xyaxis.line",
                    title: "No history yet",
                    text: "Fluff notes the free space once a day while it runs. The chart starts with the first day."
                )
                .frame(height: historyChartHeight)
            } else {
                chart
                    .frame(height: historyChartHeight)
                    .accessibilityElement()
                    .accessibilityLabel("Free space over time")
                    .accessibilityValue(HistoryCharts.freeDescription(points, tightThreshold: tightThreshold))
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let tightThreshold {
                        // Below the chart, so the label never sits on the line it describes.
                        HStack(spacing: 6) {
                            Line()
                                .stroke(HealthState.tight.color, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: 22, height: 1.5)
                            Text("Tight below \(ByteFormat.string(tightThreshold))")
                                .foregroundStyle(HealthState.tight.tone.text)
                                .monospacedDigit()
                                .fixedSize()
                        }
                        .accessibilityHidden(true)
                    }
                }
                .font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A horizontal stroke, for the legend of the dashed Tight line.
    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }

    private var caption: String {
        if let change = HistoryCharts.changeText(points) { return change }
        return "One day so far. The line appears with the second day."
    }

    private var chart: some View {
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Day", point.date), y: .value("Free", Double(point.free)))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.25), Color.accentColor.opacity(0.02)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                LineMark(x: .value("Day", point.date), y: .value("Free", Double(point.free)))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                if points.count <= 14 {
                    PointMark(x: .value("Day", point.date), y: .value("Free", Double(point.free)))
                        .foregroundStyle(Color.accentColor)
                        .symbolSize(30)
                }
            }
            if let tightThreshold {
                RuleMark(y: .value("Tight", Double(tightThreshold)))
                    .foregroundStyle(HealthState.tight.color)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            if let hovered {
                RuleMark(x: .value("Day", hovered.date))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(
                        position: .top, spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        HistoryHoverCard(date: hovered.date) {
                            Text("\(ByteFormat.string(hovered.free)) free")
                                .monospacedDigit()
                        }
                    }
                PointMark(x: .value("Day", hovered.date), y: .value("Free", Double(hovered.free)))
                    .foregroundStyle(Color.accentColor)
                    .symbolSize(70)
            }
        }
        .chartOverlay { proxy in
            HistoryHoverReader(proxy: proxy) { date, _ in
                hovered = date.flatMap { HistoryCharts.nearestFree(points, to: $0) }
            }
        }
        .chartYScale(domain: 0...yLimit)
        .chartYAxis { historyByteAxis() }
        .chartXAxis {
            AxisMarks(preset: .aligned, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
    }

    /// Top of the y axis: some room above the highest value and the Tight line.
    private var yLimit: Double {
        let highest = max(points.map(\.free).max() ?? 0, tightThreshold ?? 0)
        // More room than the values need, for the card of the hovered day.
        return max(Double(highest) * 1.3, 1)
    }
}

/// Bytes that rules found per day, stacked by category.
struct HistoryCategoryChart: View {
    let points: [HistoryCategoryPoint]
    /// The points of the day under the pointer. The legend shows their values.
    @State private var hoveredDay: [HistoryCategoryPoint] = []
    /// The category under the pointer, in the chart or in the legend. The others are dimmed.
    @State private var highlighted: OverviewCategory?

    /// - Parameters:
    ///   - hovering: A day to show as hovered from the start, for previews.
    ///   - highlighting: A category to mark from the start, for previews.
    init(points: [HistoryCategoryPoint], hovering: String? = nil, highlighting: OverviewCategory? = nil) {
        self.points = points
        _hoveredDay = State(initialValue: hovering.map { day in points.filter { $0.day == day } } ?? [])
        _highlighted = State(initialValue: highlighting)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if HistoryCharts.dayCount(points) < 2 {
                HistoryEmptyNote(
                    symbol: "chart.bar.xaxis",
                    title: "Not enough scans yet",
                    text: "This chart needs the daily scan of the cleanup rules on at least two different days."
                )
                .frame(height: historyChartHeight)
            } else {
                chart
                    .frame(height: historyChartHeight)
                    .accessibilityElement()
                    .accessibilityLabel("Reclaimable space by category over time")
                    .accessibilityValue(latest.map { "\($0.category.title) \(ByteFormat.string($0.bytes))" }.joined(separator: ", "))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(legend) { point in
                        BarLegendItem(color: point.category.color, title: point.category.title, bytes: point.bytes)
                            .opacity(highlighted == nil || highlighted == point.category ? 1 : 0.4)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside {
                                    highlighted = point.category
                                } else if highlighted == point.category {
                                    highlighted = nil
                                }
                            }
                    }
                }
                .accessibilityHidden(true)
                Text(legendCaption)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The last day, for the legend.
    private var latest: [HistoryCategoryPoint] {
        guard let day = points.last?.day else { return [] }
        return points.filter { $0.day == day }
    }

    /// What the legend lists: the day under the pointer, or the last day.
    private var legend: [HistoryCategoryPoint] { hoveredDay.isEmpty ? latest : hoveredDay }

    private var legendCaption: String {
        guard let date = hoveredDay.first?.date else { return "Sizes of the last scan. Point at the chart for another day." }
        return "Sizes on \(date.formatted(.dateTime.month(.abbreviated).day()))."
    }

    private var chart: some View {
        Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Day", point.date),
                    y: .value("Bytes", Double(point.bytes)),
                    stacking: .standard
                )
                .foregroundStyle(by: .value("Category", point.category.title))
                .opacity(highlighted == nil || highlighted == point.category ? 1 : 0.3)
            }
            if let date = hoveredDay.first?.date {
                RuleMark(x: .value("Day", date))
                    .foregroundStyle(.primary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(
                        position: .top, spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        HistoryHoverCard(date: date) {
                            if let point = hoveredDay.first(where: { $0.category == highlighted }) {
                                Text("\(point.category.title) \(ByteFormat.string(point.bytes))")
                                    .monospacedDigit()
                            } else {
                                Text("\(ByteFormat.string(hoveredDay.reduce(0) { $0 + $1.bytes })) in all")
                                    .monospacedDigit()
                            }
                        }
                    }
            }
        }
        .chartOverlay { proxy in
            HistoryHoverReader(proxy: proxy) { date, bytes in
                hoveredDay = date.map { HistoryCharts.nearestDay(points, to: $0) } ?? []
                highlighted = bytes.flatMap { HistoryCharts.category(atStackedBytes: $0, in: hoveredDay) }
            }
        }
        .chartYScale(domain: 0...yLimit)
        .chartForegroundStyleScale(
            domain: OverviewCategory.allCases.map(\.title),
            range: OverviewCategory.allCases.map { $0.color.opacity(0.8) }
        )
        .chartLegend(.hidden)
        .chartYAxis { historyByteAxis() }
        .chartXAxis {
            AxisMarks(preset: .aligned, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
    }
}

extension HistoryCategoryChart {
    /// Top of the y axis: room above the highest day for the card of the hovered day.
    fileprivate var yLimit: Double {
        var perDay: [String: Int64] = [:]
        for point in points { perDay[point.day, default: 0] += point.bytes }
        return max(Double(perDay.values.max() ?? 0) * 1.3, 1)
    }
}

/// Reports the day and the height under the pointer while it is over the plot of a chart,
/// and nil for both when it leaves.
private struct HistoryHoverReader: View {
    let proxy: ChartProxy
    let onChange: (Date?, Double?) -> Void

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard let anchor = proxy.plotFrame else { return onChange(nil, nil) }
                        let plot = geometry[anchor]
                        guard plot.contains(location) else { return onChange(nil, nil) }
                        onChange(
                            proxy.value(atX: location.x - plot.minX, as: Date.self),
                            proxy.value(atY: location.y - plot.minY, as: Double.self))
                    case .ended:
                        onChange(nil, nil)
                    }
                }
        }
        .accessibilityHidden(true)
    }
}

/// The small card over a chart with the day under the pointer and its value.
private struct HistoryHoverCard<Value: View>: View {
    let date: Date
    @ViewBuilder let value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(date.formatted(.dateTime.month(.abbreviated).day()))
                .foregroundStyle(.secondary)
            value
                .fontWeight(.medium)
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.quaternary))
        .accessibilityHidden(true)
    }
}

/// Y axis with byte counts written the way the rest of the app writes them.
@AxisContentBuilder
private func historyByteAxis() -> some AxisContent {
    AxisMarks(values: .automatic(desiredCount: 4)) { value in
        AxisGridLine()
        AxisValueLabel {
            if let bytes = value.as(Double.self) {
                // A bare zero: "0 bytes" next to gigabyte ticks reads as another unit.
                Text(bytes == 0 ? "0" : ByteFormat.string(Int64(bytes)))
                    .monospacedDigit()
            }
        }
    }
}

/// Stands in for a chart or the list when there is nothing to draw.
struct HistoryEmptyNote: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}
