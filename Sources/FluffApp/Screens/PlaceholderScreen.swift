import SwiftUI

/// Stand-in body for a screen that a later issue fills in. Lists what the app model already
/// holds for that screen, or says plainly why there is nothing to show.
struct PlaceholderScreen: View {
    let item: SidebarItem
    /// Why this screen has no data in this build. Nil when data is available.
    let unavailableReason: String?
    /// One line per fact the model holds for this screen.
    let facts: [String]

    var body: some View {
        if let reason = unavailableReason {
            ContentUnavailableView {
                Label(item.title, systemImage: item.systemImage)
            } description: {
                Text(reason)
            }
        } else {
            ContentUnavailableView {
                Label(item.title, systemImage: item.systemImage)
            } description: {
                VStack(spacing: 4) {
                    Text("This screen is not built yet. The app model already holds:")
                    ForEach(facts, id: \.self) { Text($0).monospacedDigit() }
                }
            }
        }
    }
}
