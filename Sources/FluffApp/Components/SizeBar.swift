import FluffKit
import SwiftUI

/// A horizontal bar that shows `value` as a share of `total`. Used for disk usage on the
/// Overview and for relative sizes in lists. The fill is clamped to the bar.
struct SizeBar: View {
    let value: Int64
    let total: Int64
    var tint: Color = .accentColor
    var height: CGFloat = 8

    /// Share of `total`, between 0 and 1.
    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(max(Double(value) / Double(total), 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("\(ByteFormat.string(value)) of \(ByteFormat.string(total))")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

/// Byte count as text, formatted with `ByteFormat`, monospaced digits so columns line up.
struct ByteText: View {
    let bytes: Int64
    var signed = false

    var body: some View {
        Text(signed ? ByteFormat.signedString(bytes) : ByteFormat.string(bytes))
            .monospacedDigit()
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 12) {
        SizeBar(value: 428, total: 500)
        SizeBar(value: 82, total: 1_000, tint: .orange)
        SizeBar(value: 0, total: 0)
        ByteText(bytes: 72_400_000_000)
        ByteText(bytes: 8_200_000_000, signed: true)
    }
    .padding()
    .frame(width: 320)
}
