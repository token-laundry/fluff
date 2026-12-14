import SwiftUI

/// Colors that tie a top level item in the outline to its tiles in the treemap.
/// Green and orange are left out: they mean a Safe or Review rule match.
enum ExplorePalette {
    static let colors: [Color] = [.blue, .purple, .pink, .teal, .indigo, .yellow, .cyan, .brown, .red]

    /// The color for the item at `index` among the current folder's children. Repeats after the last one.
    static func color(_ index: Int) -> Color {
        colors[((index % colors.count) + colors.count) % colors.count]
    }
}
