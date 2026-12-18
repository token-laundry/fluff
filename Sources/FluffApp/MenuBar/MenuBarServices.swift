import Foundation
import FluffKit
import ServiceManagement
import UserNotifications

/// Posts a notification to the user. Injected, so fake data mode and previews never reach the
/// system notification center and never trigger its permission prompt.
protocol NotificationPosting: Sendable {
    func post(_ notification: DiskNotification) async
}

/// Posts through `UNUserNotificationCenter`. Permission is asked the first time there is
/// something to post, not at launch. Without permission the notification is dropped.
struct SystemNotificationPoster: NotificationPosting {
    func post(_ notification: DiskNotification) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        // A nil trigger delivers right away. The identifier replaces an older notification of the same kind.
        try? await center.add(UNNotificationRequest(identifier: notification.identifier, content: content, trigger: nil))
    }
}

/// Drops every notification. Used in fake data mode and previews.
struct SilentNotificationPoster: NotificationPosting {
    func post(_ notification: DiskNotification) async {}
}

/// Registers the app as a login item.
protocol LoginItemControlling: Sendable {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool) throws
}

/// The app itself as a login item through `SMAppService`. No helper, no privileges.
struct SystemLoginItem: LoginItemControlling {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// The launch agent inside the app bundle that runs `fluff record` once an hour, which
/// records at most once a day. Registered through `SMAppService`: no root, nothing is
/// installed outside the bundle, and macOS lists it under Login Items.
struct SystemRecordAgent: LoginItemControlling {
    static let plistName = "dev.tokenlaundry.fluff.record.plist"

    private var service: SMAppService { SMAppService.agent(plistName: Self.plistName) }

    var isEnabled: Bool { service.status == .enabled }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try service.register()
        } else {
            try service.unregister()
        }
    }
}

/// Remembers the value and changes nothing. Used in fake data mode and previews.
final class FakeLoginItem: LoginItemControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false

    var isEnabled: Bool { lock.withLock { enabled } }
    func setEnabled(_ enabled: Bool) throws { lock.withLock { self.enabled = enabled } }
}

extension MenuBarServices {
    /// The one network request the app makes, and only with "Check for new versions" on. It
    /// carries no cookie, no stored credential and nothing about the person or the Mac, and
    /// nothing is cached on disk.
    static let fetchRelease: @Sendable (URL) async throws -> Data = { url in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Fluff", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

/// Everything the menu bar controller needs besides the app model.
struct MenuBarServices: Sendable {
    var notifier: any NotificationPosting
    var loginItem: any LoginItemControlling
    /// The background item that keeps recording while the app is closed.
    var recordAgent: any LoginItemControlling
    var stateStore: BackgroundScanStateStore
    /// Nil when this build has no scanner or no rule matcher. The daily check then only refreshes
    /// the health report, which still adds the free space sample to the history.
    var quickScan: BackgroundQuickScan?
    var quickRoots: [URL]
    /// Nil in fake data mode and previews, which never use the network.
    var versionChecker: VersionChecker?

    /// Real notifications, login item and history for a normal launch. Fake data mode stays
    /// off the system: nothing is posted, registered or written outside a temporary directory.
    @MainActor
    static func forModel(_ model: AppModel) -> MenuBarServices {
        if model.isFakeData {
            let stateURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("FluffFakeData", isDirectory: true)
                .appendingPathComponent("background.json")
            var quickScan: BackgroundQuickScan?
            if let scanner = model.services.scanner, let matcher = model.services.matcher {
                quickScan = BackgroundQuickScan(scanner: scanner, matcher: matcher, record: { _ in })
            }
            return MenuBarServices(
                notifier: SilentNotificationPoster(),
                loginItem: FakeLoginItem(),
                recordAgent: FakeLoginItem(),
                stateStore: BackgroundScanStateStore(fileURL: stateURL),
                quickScan: quickScan,
                quickRoots: [],
                versionChecker: nil
            )
        }

        var quickScan: BackgroundQuickScan?
        var roots: [URL] = []
        if let scanner = model.services.scanner, let matcher = model.services.matcher,
            let historyURL = try? HistoryStore.defaultFileURL(),
            let catalog = try? RuleCatalog.bundled()
        {
            let reporter = HealthReporter(history: HistoryStore(fileURL: historyURL))
            quickScan = BackgroundQuickScan(scanner: scanner, matcher: matcher) { bytes in
                try reporter.recordScan(ruleBytes: bytes)
            }
            roots = BackgroundQuickScan.quickRoots(rules: catalog.rules, home: model.scanRoot)
        }
        return MenuBarServices(
            notifier: SystemNotificationPoster(),
            loginItem: SystemLoginItem(),
            recordAgent: SystemRecordAgent(),
            stateStore: BackgroundScanStateStore(fileURL: BackgroundScanStateStore.defaultFileURL),
            quickScan: quickScan,
            quickRoots: roots,
            versionChecker: VersionChecker(fetch: Self.fetchRelease)
        )
    }
}
