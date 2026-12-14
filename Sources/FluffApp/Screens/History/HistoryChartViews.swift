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
        return max(Double(highest) * 1.2, 1)
    }
}

/// Bytes that rules found per day, stacked by category.
struct HistoryCategoryChart: View {
    let points: [HistoryCategoryPoint]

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
                    ForEach(latest) { point in
                        BarLegendItem(color: point.category.color, title: point.category.title, bytes: point.bytes)
                    }
                }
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

    private var chart: some View {
        Chart(points) { point in
            AreaMark(
                x: .value("Day", point.date),
                y: .value("Bytes", Double(point.bytes)),
                stacking: .standard
            )
            .foregroundStyle(by: .value("Category", point.category.title))
        }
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
