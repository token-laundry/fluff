import FluffKit
import SwiftUI

/// The main window: sidebar with the five sections and the selected screen.
struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.openWindow) private var openWindow
    /// Size of the window's content. The Clean up sheet sizes itself by it.
    @State private var windowSize = CGSize(width: Layout.minWindowWidth, height: Layout.minWindowHeight)

    var body: some View {
        @Bindable var model = model
        @Bindable var onboarding = onboarding
        // The sidebar never hides. Collapsed, it is a rail of icons, see `Sidebar`.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            Sidebar()
        } detail: {
            screen(for: model.selection)
                .navigationTitle(model.selection.title)
                .navigationSubtitle(model.isFakeData ? "Sample data" : "")
                // One confirmation sheet for every plan: the Clean up selection and what is
                // sent to the Trash from Explore or from the Files lists.
                .sheet(isPresented: cleanUpSheetBinding(model.cleanUp)) {
                    CleanUpSheet(cleanUp: model.cleanUp, windowSize: windowSize)
                }
        }
        .frame(minWidth: Layout.minWindowWidth, minHeight: Layout.minWindowHeight)
        // Space is freed and filled while Fluff is in the background, so read the disk again
        // when it comes back. Reading it is cheap and changes nothing.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshHealth() }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onChange(of: proxy.size, initial: true) { _, size in windowSize = size }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(SidebarCommands.toggleTitle(model), systemImage: "sidebar.left") {
                    model.settings.sidebarCollapsed.toggle()
                }
                .help("\(SidebarCommands.toggleTitle(model)) (Control-Command-S)")
            }
            ToolbarItem(placement: .primaryAction) {
                ScanButton()
            }
            ToolbarItem(placement: .primaryAction) {
                // Command-Slash here, Command-? on the Help menu item: both open the list.
                Button("Keyboard Shortcuts", systemImage: "questionmark.circle") {
                    openWindow(id: ShortcutCatalog.windowID)
                }
                .keyboardShortcut("/", modifiers: .command)
                .help("Keyboard shortcuts (Command-?)")
            }
        }
        .task { await model.start() }
        .onAppear { onboarding.presentOnLaunchIfNeeded(settings: model.settings) }
        .sheet(isPresented: $onboarding.isPresented, onDismiss: { model.settings.onboardingShown = true }) {
            OnboardingView()
                .environment(model)
                .environment(onboarding)
        }
    }

    /// The sheet is up from the moment a plan is reviewed until its results are dismissed.
    /// Closing it never runs anything, and it cannot be closed while a plan runs.
    private func cleanUpSheetBinding(_ cleanUp: CleanUpViewModel) -> Binding<Bool> {
        Binding(
            get: { cleanUp.phase != .choosing },
            set: { shown in
                guard !shown else { return }
                switch cleanUp.phase {
                case .confirming: cleanUp.cancelReview()
                case .finished: cleanUp.dismissResults()
                case .choosing, .running: break
                }
            }
        )
    }

    @ViewBuilder
    private func screen(for item: SidebarItem) -> some View {
        switch item {
        case .overview: OverviewScreen()
        case .cleanUp: CleanUpScreen()
        case .explore: ExploreScreen()
        case .files: FilesScreen()
        case .history: HistoryScreen()
        }
    }
}

/// Starts a scan, or shows progress and cancels while one runs.
private struct ScanButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isScanning {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Scanning")
                Button("Stop", systemImage: "stop.fill") { model.cancelScan() }
                    .help("Stop the scan")
            }
            .padding(.horizontal, 10)
        } else {
            Button("Scan", systemImage: "arrow.clockwise") { model.startScan() }
                .disabled(!model.canScan)
                .help(model.canScan ? "Scan the home folder" : "Scanning is not available in this build yet")
        }
    }
}

/// The View menu: collapse or expand the sidebar, and Command-1 to Command-5 for the sections.
struct SidebarCommands: Commands {
    let model: AppModel

    /// "Collapse Sidebar" or "Expand Sidebar", for the menu item and the toolbar button.
    @MainActor
    static func toggleTitle(_ model: AppModel) -> String {
        model.settings.sidebarCollapsed ? "Expand Sidebar" : "Collapse Sidebar"
    }

    var body: some Commands {
        // In place of the system item, which hides the sidebar completely.
        CommandGroup(replacing: .sidebar) {
            Button(Self.toggleTitle(model)) { model.settings.sidebarCollapsed.toggle() }
                .keyboardShortcut("s", modifiers: [.control, .command])
            Divider()
            ForEach(SidebarItem.allCases) { item in
                Button(item.title) { model.selection = item }
                    .keyboardShortcut(KeyEquivalent(item.keyEquivalent), modifiers: .command)
            }
            Divider()
        }
    }
}

#Preview {
    MainWindow()
        .environment(AppModel.preview())
        .environment(OnboardingModel(arguments: []))
        .frame(width: 900, height: 600)
}
