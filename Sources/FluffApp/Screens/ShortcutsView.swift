import SwiftUI

/// Every keyboard shortcut the app has, grouped by where it works. The window behind
/// Help > Keyboard Shortcuts and the button in Settings.
enum ShortcutCatalog {
    struct Entry: Identifiable {
        var id: String { keys + what }
        /// The keys as they are printed on a Mac keyboard, such as "Command-1".
        let keys: String
        let what: String
    }

    struct Section: Identifiable {
        var id: String { title }
        let title: String
        let entries: [Entry]
    }

    /// The id of the window, for `openWindow`.
    static let windowID = "shortcuts"

    static var sections: [Section] {
        [
            Section(
                title: "Everywhere",
                entries: SidebarItem.allCases.map { Entry(keys: "Command-\($0.keyEquivalent)", what: "Show \($0.title)") } + [
                    Entry(keys: "Control-Command-S", what: "Collapse the sidebar to icons, or expand it"),
                    Entry(keys: "Hold Command", what: "Show the numbers of the sections in the sidebar"),
                    Entry(keys: "Command-Comma", what: "Open Settings"),
                    Entry(keys: "Command-?, Command-Slash", what: "Show this list"),
                    Entry(keys: "Tab, Shift-Tab", what: "Move between controls"),
                    Entry(keys: "Space", what: "Tick or untick the focused checkbox"),
                ]),
            Section(
                title: "Clean up",
                entries: [
                    Entry(keys: "Return", what: "Review the selected actions. Nothing is removed yet"),
                    Entry(keys: "Escape", what: "Close the confirmation sheet without removing anything"),
                    Entry(keys: "Command-A", what: "Tick or untick every action on the confirmation sheet"),
                ]),
            Section(
                title: "Explore",
                entries: [
                    Entry(keys: "Command-Up Arrow", what: "Go to the enclosing folder"),
                    Entry(keys: "Right Arrow, Left Arrow", what: "Open or close the selected folder in the outline"),
                    Entry(keys: "Space, Command-Y", what: "Quick Look"),
                    Entry(keys: "Shift-Command-R", what: "Reveal in Finder"),
                    Entry(keys: "Command-Delete", what: "Move to Trash, after the confirmation sheet"),
                ]),
            Section(
                title: "Files",
                entries: [
                    Entry(keys: "Space, Command-Y", what: "Quick Look"),
                    Entry(keys: "Shift-Command-R", what: "Reveal in Finder"),
                    Entry(keys: "Command-E", what: "Show in Explore"),
                    Entry(keys: "Command-Delete", what: "Move to Trash, after the confirmation sheet"),
                ]),
        ]
    }
}

/// The list of keyboard shortcuts.
struct ShortcutsView: View {
    var body: some View {
        Form {
            ForEach(ShortcutCatalog.sections) { section in
                Section(section.title) {
                    ForEach(section.entries) { entry in
                        LabeledContent {
                            Text(entry.keys)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        } label: {
                            Text(entry.what)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(entry.what): \(entry.keys)")
                    }
                }
            }
            Section {
                Text("With Keyboard navigation turned on in System Settings > Keyboard, Tab reaches every control.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 420, idealHeight: 640)
    }
}

/// Help > Keyboard Shortcuts, in place of the Help item that would open an empty help book.
struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: ShortcutCatalog.windowID) }
                .keyboardShortcut("?", modifiers: .command)
        }
    }
}

#Preview {
    ShortcutsView()
}
