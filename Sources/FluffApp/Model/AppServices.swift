import Foundation
import FluffKit

/// The `FluffKit` implementations the app talks to, one per protocol from section 12 of
/// docs/design.md. A nil service means this build has no implementation for it yet, and the
/// screens that need it show an empty state instead of numbers.
struct AppServices: Sendable {
    var scanner: (any Scanning)?
    var matcher: (any RuleMatching)?
    /// Runs plans the user approved on the confirmation sheet: the Clean up selection, and
    /// what is sent to the Trash from Explore or the Files lists. Only the Clean up view model
    /// holds it.
    var cleaner: (any CleanUpRunning)?
    var health: (any HealthReporting)?
    /// Turns selected findings into the actions the confirmation sheet lists.
    var planBuilder = ExecutorPlanBuilder()
    /// What the Files screen reads from the disk: the guard's answer per file and the
    /// duplicate finder. It only reads.
    var files: FilesServices
    /// "Never suggest this": adds a rule id to `ignore.json`.
    var ignoreRule: @Sendable (String) throws -> Void = { _ in }

    /// The real implementations for the user's home folder: the rule engine on the bundled
    /// catalog and the executor behind the guard, through `ManualTrashExecutor`, which adds the
    /// one rule a manual pick from Explore needs and changes nothing else. The matcher and the executor both read
    /// `ignore.json` again on every pass, so an ignored rule takes effect at once.
    static var live: AppServices {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return AppServices(
            scanner: DiskScanner(),
            matcher: BundledRuleMatcher(home: home),
            cleaner: ManualTrashExecutor(home: home),
            health: (try? HistoryStore.defaultFileURL()).map { HealthReporter.named(history: HistoryStore(fileURL: $0)) },
            planBuilder: ExecutorPlanBuilder(),
            files: .live(home: home),
            ignoreRule: { try IgnoreListStore(home: home).addRule($0) }
        )
    }

    /// Fixed sample data for UI work and SwiftUI previews. Never touches the disk: the cleaner
    /// only reports, ignoring a rule writes nothing, and every sample tool counts as installed.
    static var fake: AppServices {
        AppServices(
            scanner: FakeScanner(),
            matcher: FakeRuleMatcher(),
            cleaner: FakeCleaner(),
            health: FakeHealthReporter(),
            planBuilder: ExecutorPlanBuilder(isToolInstalled: { _ in true }),
            files: FakeFiles.services,
            ignoreRule: { _ in }
        )
    }
}

/// How the app was started.
struct LaunchOptions: Sendable, Equatable {
    /// Launch argument that switches on fake data mode: `Fluff.app/Contents/MacOS/Fluff --fake-data`.
    static let fakeDataArgument = "--fake-data"

    var useFakeData: Bool

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        useFakeData = arguments.contains(Self.fakeDataArgument)
    }
}
