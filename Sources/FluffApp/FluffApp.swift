import FluffKit
import SwiftUI

@main
struct FluffApp: App {
    init() {
        // Before any store opens its file: bring over what the app kept under its old name.
        LegacyData.carryOver()
    }

    /// One model for the whole app. Start with `--fake-data` to use fixed sample data.
    @State private var model = AppModel.forLaunch()
    /// Onboarding sheet state. Start with `--show-onboarding` to open it even after it was shown.
    @State private var onboarding = OnboardingModel()
    /// Background work behind the menu bar item: health checks, the daily quick scan, notifications.
    @State private var menuBar = MenuBarController()

    var body: some Scene {
        Window("Fluff", id: "main") {
            MainWindow()
                .environment(model)
                .environment(onboarding)
        }
        .commands {
            SidebarCommands(model: model)
            HelpCommands()
        }

        Window("Keyboard Shortcuts", id: ShortcutCatalog.windowID) {
            ShortcutsView()
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environment(model)
                .environment(onboarding)
                .environment(menuBar)
        }

        MenuBarScene(model: model, controller: menuBar)
    }
}
