import SwiftUI

/// One colored part of a `SegmentedBar`.
struct BarSegment: Identifiable {
    let id: String
    let bytes: Int64
    let color: Color
}

/// A horizontal bar split into colored parts, each sized by its share of `total`. Space not
/// covered by a segment shows the empty track. Segments with bytes stay at least 2 points wide,
/// so a small part is still visible. Callers give the bar its accessibility text.
struct SegmentedBar: View {
    let segments: [BarSegment]
    let total: Int64
    var height: CGFloat = 12

    var body: some View {
        GeometryReader { proxy in
            let widths = widths(in: proxy.size.width)
            ZStack(alignment: .leading) {
                Rectangle().fill(.quaternary)
                HStack(spacing: 0) {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                        Rectangle()
                            .fill(segment.color)
                            .frame(width: widths[index])
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: height / 3))
        }
        .frame(height: height)
    }

    private func widths(in width: CGFloat) -> [CGFloat] {
        guard total > 0, width > 0 else { return segments.map { _ in 0 } }
        var remaining = width
        return segments.map { segment in
            guard segment.bytes > 0 else { return 0 }
            let share = CGFloat(Double(segment.bytes) / Double(total)) * width
            let w = min(max(share, 2), remaining)
            remaining -= w
            return w
        }
    }
}

/// Color swatch and label under a bar.
struct BarLegendItem: View {
    let color: Color
    let title: String
    let bytes: Int64

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(title)
            ByteText(bytes: bytes)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .lineLimit(1)
    }
}

#Preview {
    VStack(alignment: .leading) {
        SegmentedBar(
            segments: [
                BarSegment(id: "a", bytes: 300, color: .gray),
                BarSegment(id: "b", bytes: 20, color: .green),
                BarSegment(id: "c", bytes: 1, color: .orange),
            ],
            total: 500
        )
        BarLegendItem(color: .green, title: "Safe to clean", bytes: 19_000_000_000)
    }
    .padding()
    .frame(width: 400)
}
