import Foundation

/// The five sections of the main window, in sidebar order.
enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case overview
    case cleanUp
    case explore
    case files
    case history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .cleanUp: "Clean up"
        case .explore: "Explore"
        case .files: "Files"
        case .history: "History"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .cleanUp: "sparkles"
        case .explore: "square.grid.3x3.square"
        case .files: "doc.on.doc"
        case .history: "clock.arrow.circlepath"
        }
    }

    /// Command-1 to Command-5 in the View menu.
    var keyEquivalent: Character {
        switch self {
        case .overview: "1"
        case .cleanUp: "2"
        case .explore: "3"
        case .files: "4"
        case .history: "5"
        }
    }
}
