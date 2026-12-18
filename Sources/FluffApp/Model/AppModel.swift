import Foundation
import FluffKit
import Observation

/// Where the current scan stands.
enum ScanState: Equatable {
    /// No scanner in this build, so scanning cannot start.
    case unavailable
    /// Ready, nothing scanned yet in this session.
    case idle
    /// Running. Progress is nil until the first progress event arrives.
    case scanning(ScanProgress?)
    /// The last scan finished and `AppModel.tree` holds its result.
    case finished
    /// The last scan or rule matching failed.
    case failed(String)
}

/// Where the health report stands.
enum HealthLoadState: Equatable {
    case unavailable
    case loading
    case loaded
    case failed(String)
}

/// Owns everything the screens show. Talks to `FluffKit` only through the protocols in
/// `AppServices`, so screens work the same with the real engines and with fake data.
@MainActor
@Observable
final class AppModel {
    // MARK: Navigation

    var selection: SidebarItem = .overview
    /// Path of an item Explore should select when it is shown next. Explore clears it.
    var exploreReveal: String?
    /// Tier the Clean up screen shows. Set by the Overview cards, nil shows all.
    var cleanUpTierFilter: Tier? {
        get { cleanUp.tierFilter }
        set { cleanUp.tierFilter = newValue }
    }
    /// The Clean up screen: selection, confirmation sheet, run and results. The only holder of the cleaner.
    let cleanUp: CleanUpViewModel
    /// The Files screen: large and old files, duplicates, and what of them goes into a plan.
    let files: FilesViewModel

    // MARK: Scan and findings

    private(set) var scanState: ScanState
    /// The last finished scan.
    private(set) var tree: SizeTree?
    /// Paths the running or last scan could not read.
    private(set) var skipped: [SkippedPath] = []
    /// Findings for the last scan, largest first.
    private(set) var findings: [Finding] = [] {
        didSet { cleanUp.setFindings(findings) }
    }

    // MARK: Health

    private(set) var healthState: HealthLoadState
    private(set) var health: HealthReport?

    // MARK: Settings

    /// Saved to `settings.json` on every change.
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            saveSettings()
        }
    }

    /// Set when the settings file could not be read or written. Shown in the Settings window.
    private(set) var settingsError: String?

    // MARK: Environment

    let services: AppServices
    /// True when the app runs on fixed sample data.
    let isFakeData: Bool
    /// Where a scan starts.
    let scanRoot: URL

    var canScan: Bool { services.scanner != nil }
    /// Rules that gave no answer in the last scan, such as Docker without a running daemon.
    private(set) var unavailableRules: [UnavailableRule] = []

    /// Findings an action can be planned for. Totals of what can be got back use these.
    var reclaimableFindings: [Finding] {
        findings.filter { !cleanUp.unplannable.contains($0.id) }
    }

    /// The largest things in the last scan that no rule covers.
    var uncovered: [UncoveredItem] {
        guard let tree else { return [] }
        return UncoveredSpace.largest(in: tree, findings: findings)
    }

    /// Shows `item` selected in Explore.
    func showInExplore(_ item: UncoveredItem) {
        exploreReveal = item.id
        selection = .explore
    }

    /// Shows a file of the large files list selected in Explore.
    func showInExplore(_ file: LargeFile) {
        exploreReveal = file.id
        selection = .explore
    }

    var isScanning: Bool {
        if case .scanning = scanState { return true }
        return false
    }

    private let settingsStore: SettingsStore
    private var scanTask: Task<Void, Never>?

    init(
        services: AppServices,
        settingsStore: SettingsStore,
        isFakeData: Bool = false,
        scanRoot: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.services = services
        self.settingsStore = settingsStore
        self.isFakeData = isFakeData
        self.scanRoot = scanRoot
        cleanUp = CleanUpViewModel(
            cleaner: services.cleaner,
            planBuilder: services.planBuilder,
            home: scanRoot,
            ignoreRule: services.ignoreRule
        )
        files = FilesViewModel(cleanUp: cleanUp, services: services.files, home: scanRoot, removalEnabled: !isFakeData)
        scanState = services.scanner == nil ? .unavailable : .idle
        healthState = services.health == nil ? .unavailable : .loading

        do {
            settings = try settingsStore.load()
        } catch {
            settings = .defaults
            settingsError = "Could not read the settings file. Defaults are in use. \(error.localizedDescription)"
        }

        if !isFakeData, services.cleaner != nil {
            cleanUp.blockers = CleanUpBlockers(home: scanRoot, planBuilder: services.planBuilder)
        }

        // Findings that were cleaned or ignored leave every screen, not only the Clean up list.
        cleanUp.onRunFinished = { [weak self] in
            guard let self else { return }
            // What went to the Trash leaves the Files lists at once.
            if let outcome = self.cleanUp.outcome { self.files.runFinished(outcome) }
            Task { await self.refreshHealthAfterChange() }
            // The tree and the remaining findings describe the disk before the run. Scan again
            // so Explore and Clean up show what is there now. Sample data has nothing to rescan.
            if !self.isFakeData { self.startScan() }
        }
        cleanUp.onFindingsRemoved = { [weak self] ids in
            guard let self else { return }
            self.findings = self.findings.filter { !ids.contains($0.id) }
        }
    }

    /// Builds the model for this launch. Fake data mode keeps its settings in a temporary
    /// directory so it never changes the real settings file.
    static func forLaunch(_ options: LaunchOptions = LaunchOptions()) -> AppModel {
        if options.useFakeData {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("FluffFakeData", isDirectory: true)
                .appendingPathComponent("settings.json")
            return AppModel(
                services: .fake,
                settingsStore: SettingsStore(fileURL: url),
                isFakeData: true,
                scanRoot: SampleData.homeURL
            )
        }
        return AppModel(services: .live, settingsStore: SettingsStore(fileURL: SettingsStore.defaultFileURL))
    }

    // MARK: Actions

    /// Loads the health report and, in fake data mode, runs a first scan so every screen has data.
    func start() async {
        await refreshHealth()
        if isFakeData, scanState == .idle {
            startScan()
        }
    }

    func refreshHealth() async {
        guard let reporter = services.health else {
            healthState = .unavailable
            return
        }
        // A reload keeps the numbers on screen instead of flashing the loading state.
        if health == nil { healthState = .loading }
        do {
            health = try await reporter.report()
            healthState = .loaded
        } catch {
            healthState = .failed(error.localizedDescription)
        }
    }

    /// Reads the disk again after a cleanup or a Put Back. The volume can take a moment to
    /// report freed space, so it is read twice.
    func refreshHealthAfterChange() async {
        await refreshHealth()
        try? await Task.sleep(for: .seconds(2))
        await refreshHealth()
    }

    /// Starts a full scan of `scanRoot`, then matches rules against the result.
    /// Does nothing without a scanner or while a scan runs.
    func startScan() {
        guard let scanner = services.scanner, !isScanning else { return }
        let matcher = services.matcher
        let root = scanRoot
        scanState = .scanning(nil)
        skipped = []

        scanTask = Task { [weak self] in
            var finishedTree: SizeTree?
            for await event in scanner.scan(root, mode: .full) {
                guard let self else { return }
                switch event {
                case .progress(let progress):
                    self.scanState = .scanning(progress)
                case .skipped(let path):
                    self.skipped.append(path)
                case .finished(let tree):
                    finishedTree = tree
                }
            }
            guard let self else { return }
            guard let tree = finishedTree else {
                // Cancelled before the scan finished. Keep the previous result.
                self.scanState = self.tree == nil ? .idle : .finished
                return
            }
            self.tree = tree
            self.cleanUp.scannedAt = Date()
            do {
                let result = try await matcher?.evaluate(tree) ?? RuleEvaluation(findings: [], unavailable: [])
                self.unavailableRules = result.unavailable
                self.findings = result.findings.sorted { $0.bytes > $1.bytes }
                self.files.setScan(tree: tree, matched: self.findings.matchedURLs)
                self.scanState = .finished
            } catch {
                self.findings = []
                self.scanState = .failed(error.localizedDescription)
            }
            // The scan shows what is on disk now, so the free space beside it must be from now
            // too: space freed outside Fluff would otherwise show only at the next timed check.
            await self.refreshHealth()
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
    }

    // MARK: Private

    private func saveSettings() {
        do {
            try settingsStore.save(settings)
            settingsError = nil
        } catch {
            settingsError = "Could not save settings. \(error.localizedDescription)"
        }
    }
}

extension AppModel {
    /// A model on fake data for SwiftUI previews. Settings go to a temporary file.
    static func preview() -> AppModel {
        AppModel.forLaunch(LaunchOptions(arguments: [LaunchOptions.fakeDataArgument]))
    }
}
