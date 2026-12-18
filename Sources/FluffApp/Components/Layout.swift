import SwiftUI

/// The numbers every main screen shares, so wide and narrow windows look the same everywhere.
///
/// One strategy for all screens: content sits in one column that is at most `maxContentWidth`
/// wide, centered in the window, with `contentPadding` around it. Bars that span the window
/// (filter bar, footer, breadcrumb) keep their background edge to edge and put their content
/// in the same column. Explore is the exception for width only: a treemap gains from every
/// point, so it uses the whole window with the same padding.
enum Layout {
    /// Smallest content of the main window, below the toolbar. With the toolbar the window is
    /// about 900 by 600 at its smallest. Explore needs this width to show the treemap next
    /// to the outline, and both sheets fit inside this height.
    static let minWindowWidth: CGFloat = 900
    static let minWindowHeight: CGFloat = 548
    /// Width of the sidebar when it is collapsed to icons. Wide enough for the window buttons.
    static let sidebarRailWidth: CGFloat = 78

    /// Widest the content of a screen grows.
    static let maxContentWidth: CGFloat = 1200
    /// Space between the content and the edge of the detail area.
    static let contentPadding: CGFloat = 24
    /// Space between two sections of a screen.
    static let sectionSpacing: CGFloat = 28
    /// Space between a section title and its content.
    static let titleSpacing: CGFloat = 10
    /// Vertical padding of a bar that spans the window.
    static let barPadding: CGFloat = 10

    /// Share of the window a sheet takes, within its own limits.
    static let sheetShare: CGFloat = 0.66
    /// Room a sheet leaves above and below itself inside the window.
    static let sheetMargin: CGFloat = 96

    /// A sheet side: `share` of the window side, never under `minimum` or over `maximum`, and
    /// never more than the window has room for.
    static func sheetLength(window: CGFloat, minimum: CGFloat, maximum: CGFloat, margin: CGFloat = 0) -> CGFloat {
        let wanted = min(max(window * sheetShare, minimum), maximum)
        guard window > 0 else { return minimum }
        return max(min(wanted, window - margin), min(minimum, window - margin))
    }
}

extension View {
    /// Puts the view in the shared content column: capped width, centered, leading text.
    func contentColumn() -> some View {
        frame(maxWidth: Layout.maxContentWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    /// The column plus the shared horizontal padding, for bars that span the window.
    func barColumn(vertical: CGFloat = Layout.barPadding) -> some View {
        frame(maxWidth: Layout.maxContentWidth, alignment: .leading)
            .padding(.horizontal, Layout.contentPadding)
            .padding(.vertical, vertical)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Title of a section on a main screen. One style everywhere.
struct SectionTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.headline)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}
