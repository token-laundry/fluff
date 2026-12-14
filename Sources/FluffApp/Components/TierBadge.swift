import FluffKit
import AppKit
import SwiftUI

extension Tier {
    /// Label shown in badges and lists.
    var title: String {
        switch self {
        case .safe: "Safe"
        case .review: "Review"
        case .manual: "Manual"
        }
    }

    /// The one color a tier uses everywhere, including the treemap.
    var color: Color {
        switch self {
        case .safe: .green
        case .review: .orange
        case .manual: .secondary
        }
    }
}

/// The colors of a tinted badge. The fill is a light tint of the color, and the text is a
/// darker shade of it in light mode and a lighter one in dark mode, so the label keeps a
/// contrast of at least 4.5 to 1 against its own tint in both appearances.
enum BadgeTone {
    case green
    case orange
    case red
    case neutral

    /// The plain system color, for bars, swatches and symbols.
    var color: Color {
        switch self {
        case .green: .green
        case .orange: .orange
        case .red: .red
        case .neutral: .secondary
        }
    }

    /// Text on the tint, and colored text on a window or popover background.
    var text: Color {
        switch self {
        case .green: Self.adaptive(light: (0.04, 0.40, 0.14), dark: (0.40, 0.90, 0.50))
        case .orange: Self.adaptive(light: (0.58, 0.29, 0.00), dark: (1.00, 0.72, 0.30))
        case .red: Self.adaptive(light: (0.70, 0.07, 0.10), dark: (1.00, 0.55, 0.52))
        case .neutral: .secondary
        }
    }

    var fill: Color {
        self == .neutral ? Color.secondary.opacity(0.18) : color.opacity(0.18)
    }

    private static func adaptive(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let (red, green, blue) = isDark ? dark : light
                return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
            })
    }
}

extension Tier {
    var tone: BadgeTone {
        switch self {
        case .safe: .green
        case .review: .orange
        case .manual: .neutral
        }
    }
}

/// Small capsule with the tier name, as in the Clean up list.
struct TierBadge: View {
    let tier: Tier

    var body: some View {
        Text(tier.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tier.tone.text)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(tier.tone.fill, in: Capsule())
            .fixedSize()
            .accessibilityLabel("Tier: \(tier.title)")
    }
}

#Preview {
    HStack {
        ForEach(Tier.allCases, id: \.self) { TierBadge(tier: $0) }
    }
    .padding()
}
