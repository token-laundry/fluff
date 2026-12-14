import Foundation
import FluffKit
import Observation

/// Runs the background work behind the menu bar item: a periodic health check, the daily quick
/// scan, notifications and the login item. The decisions live in `FluffKit`
/// (`BackgroundScanSchedule`, `NotificationPolicy`); this class only wires them to the app.
/// It reads from disk and never cleans anything.
@MainActor
@Observable
final class MenuBarController {
    /// Findings of the last background quick scan in this session.
    private(set) var backgroundFindings: [Finding]?
    /// Set when the login item could not be switched. Shown in the Settings window.
    private(set) var loginItemError: String?

    @ObservationIgnored private var model: AppModel?
    @ObservationIgnored private var services: MenuBarServices?
    @ObservationIgnored private var loop: Task<Void, Never>?

    /// Starts the background loop once. Later calls do nothing.
    func start(model: AppModel) {
        guard loop == nil else { return }
        self.model = model
        services = MenuBarServices.forModel(model)
        syncLoginItem()
        observeLoginItemSetting()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: .seconds(BackgroundScanSchedule.checkInterval))
            }
        }
    }

    /// What the gauge and the popover show. Nil until the first health report is in.
    func summary(for model: AppModel) -> MenuBarSummary? {
        guard let report = model.health else { return nil }
        return MenuBarSummary(report: report, safeBytes: safeBytes(for: model))
    }

    /// Text under the "Open at login" toggle.
    var loginItemCaption: String {
        loginItemError ?? "Starts Fluff when you log in, so the menu bar item is always there."
    }

    // MARK: Background check

    /// One round: quick scan when it is due, fresh health report, then notifications.
    func check() async {
        guard let model, let services else { return }
        var state = services.stateStore.load()

        await runQuickScanIfDue(model: model, services: services, state: &state)
        await model.refreshHealth()

        if let report = model.health {
            let decision = NotificationPolicy.decide(
                enabled: model.settings.notificationsEnabled,
                state: report.state,
                free: report.free,
                growers: report.topGrowers,
                today: HistoryDay.number(of: HistoryDay.string(for: Date())) ?? 0,
                memory: state.notifications
            )
            state.notifications = decision.memory
            for notification in decision.notifications {
                await services.notifier.post(notification)
            }
        }
        // Best effort. Without the file the next launch runs one extra quick scan.
        try? services.stateStore.save(state)
    }

    private func runQuickScanIfDue(model: AppModel, services: MenuBarServices, state: inout BackgroundScanState) async {
        // Not before onboarding explained what the app reads, and not next to a scan the user started.
        guard let quickScan = services.quickScan, model.settings.onboardingShown, !model.isScanning,
            BackgroundScanSchedule.isQuickScanDue(
                lastSuccess: state.lastQuickScan, lastAttempt: state.lastQuickScanAttempt, now: Date())
        else { return }

        state.lastQuickScanAttempt = Date()
        try? services.stateStore.save(state)
        if let findings = try? await quickScan.run(home: model.scanRoot, roots: services.quickRoots) {
            backgroundFindings = findings.sorted { $0.bytes > $1.bytes }
            state.lastQuickScan = Date()
        }
    }

    /// Safe total from the newest findings: a scan the user ran wins over the background scan.
    private func safeBytes(for model: AppModel) -> Int64? {
        guard model.services.matcher != nil else { return nil }
        if model.scanState == .finished {
            return OverviewSummary.tierTotals(model.reclaimableFindings).safe
        }
        return backgroundFindings.map { OverviewSummary.tierTotals($0).safe }
    }

    // MARK: Login item

    /// Brings the login item in line with the setting. Does nothing when they already agree.
    private func syncLoginItem() {
        guard let model, let services else { return }
        let wanted = model.settings.launchAtLogin
        guard services.loginItem.isEnabled != wanted else {
            loginItemError = nil
            return
        }
        do {
            try services.loginItem.setEnabled(wanted)
            loginItemError = nil
        } catch {
            loginItemError = "Could not \(wanted ? "add" : "remove") the login item. \(error.localizedDescription)"
        }
    }

    /// Calls `syncLoginItem` whenever the "Open at login" setting changes.
    private func observeLoginItemSetting() {
        withObservationTracking {
            _ = model?.settings.launchAtLogin
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.syncLoginItem()
                self?.observeLoginItemSetting()
            }
        }
    }
}
