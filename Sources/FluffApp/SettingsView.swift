import FluffKit
import SwiftUI

/// The Settings window. Every change is saved to `settings.json` right away by the app model.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(MenuBarController.self) private var menuBar
    @Environment(\.openWindow) private var openWindow

    @State private var copied = false
    @State private var copiedEntry = false

    /// Puts `text` on the clipboard and says so on the button for a moment.
    private func copy(_ text: String, entry: Bool = false) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        if entry { copiedEntry = true } else { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if entry { copiedEntry = false } else { copied = false }
        }
    }

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                // The description is part of the toggle's label, so no divider splits them.
                Toggle(isOn: $model.settings.notificationsEnabled) {
                    Text("Show notifications")
                    Text("Only when the disk gets tight or critical, is about to fill up, or when something grows fast.")
                }
                Toggle(isOn: $model.settings.launchAtLogin) {
                    Text("Open at login")
                    Text(menuBar.loginItemCaption)
                }
                Toggle(isOn: $model.settings.recordWhileClosed) {
                    Text("Keep recording while Fluff is closed")
                    Text(menuBar.recordAgentCaption)
                }
            }
            Section {
                Toggle(isOn: $model.settings.versionCheckEnabled) {
                    Text("Check for new versions")
                    Text("Asks GitHub once a day which version is the newest. This is the only time Fluff uses the network, and it installs nothing.")
                }
                if let update = menuBar.availableUpdate {
                    LabeledContent {
                        Button("View Release") { NSWorkspace.shared.open(update.page) }
                            .accessibilityLabel("Open the release page of Fluff \(update.version.description)")
                    } label: {
                        Text("Fluff \(update.version.description) is available")
                        Text("You have \(FluffVersion.current).")
                    }
                } else {
                    LabeledContent("Version", value: FluffVersion.current)
                }
            }
            Section {
                LabeledContent {
                    Button("Show Again") {
                        openWindow(id: "main")
                        onboarding.present()
                    }
                    .accessibilityLabel("Show onboarding again")
                } label: {
                    Text("Onboarding")
                    Text("What Fluff does, Full Disk Access, and the first scan.")
                }
                LabeledContent {
                    Button("Show") { openWindow(id: ShortcutCatalog.windowID) }
                        .accessibilityLabel("Show keyboard shortcuts")
                } label: {
                    Text("Keyboard shortcuts")
                    Text("Every shortcut of the app in one list. Also in the Help menu.")
                }
            }
            Section {
                if let setup = AssistantSetup.bundled(in: Bundle.main.bundleURL) {
                    LabeledContent {
                        Button(copied ? "Copied" : "Copy Command") { copy(setup.claudeCodeCommand) }
                            .accessibilityLabel("Copy the command that connects Claude Code")
                    } label: {
                        Text("Claude Code")
                        Text("Paste the command into Terminal, then start a new session.")
                    }
                    LabeledContent {
                        Button(copiedEntry ? "Copied" : "Copy Entry") { copy(setup.jsonEntry, entry: true) }
                            .accessibilityLabel("Copy the server entry for other assistants")
                    } label: {
                        Text("Other assistants")
                        Text("An entry for the mcpServers part of their settings file.")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Try asking")
                        ForEach(AssistantSetup.exampleQuestions, id: \.self) { question in
                            Text(question)
                                .foregroundStyle(.secondary)
                        }
                        Text("In Claude Code, type \(AssistantSetup.claudeCodeCommandPrefix) to pick one as a command.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text("This build does not carry the assistant connection.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("AI assistants")
            } footer: {
                Text(
                    "An assistant on this Mac can ask Fluff about the disk. It can read and plan, it cannot remove anything. Fluff sends nothing anywhere, but with a cloud model the folder names and paths the assistant reads leave your Mac."
                )
            }
            if let error = model.settingsError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview {
    SettingsView()
        .environment(AppModel.preview())
        .environment(OnboardingModel(arguments: []))
        .environment(MenuBarController())
}
