import AppKit
import Foundation
import FluffKit
import Observation

/// Drives the onboarding sheet: whether it is open, which step shows, and the live Full Disk
/// Access status. The access check only lists folders, so polling it has no side effects.
@MainActor
@Observable
final class OnboardingModel {
    var isPresented = false
    var step: OnboardingStep = .promise
    /// Nil until the first check finishes.
    private(set) var accessStatus: FullDiskAccessStatus?

    private let checker: any FullDiskAccessChecking
    private let arguments: [String]
    private var checkedLaunch = false

    init(
        checker: any FullDiskAccessChecking = FullDiskAccessCheck(),
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        self.checker = checker
        self.arguments = arguments
    }

    /// Opens onboarding on the first launch, or when started with `--show-onboarding`.
    /// Runs once per launch, so reopening the main window does not bring it back.
    func presentOnLaunchIfNeeded(settings: AppSettings) {
        guard !checkedLaunch else { return }
        checkedLaunch = true
        if OnboardingLaunch.shouldShow(settings: settings, arguments: arguments) {
            present()
        }
    }

    /// Opens onboarding at the first step. Used on launch and from Settings.
    func present() {
        step = .promise
        isPresented = true
    }

    func goForward() {
        if let next = step.next {
            step = next
        } else {
            isPresented = false
        }
    }

    func goBack() {
        if let previous = step.previous { step = previous }
    }

    /// Runs the access check off the main thread and stores the result.
    func refreshAccess() async {
        let checker = checker
        let status = await Task.detached(priority: .userInitiated) { checker.status() }.value
        accessStatus = status
    }

    /// Opens System Settings at Privacy & Security > Full Disk Access. Changes nothing itself.
    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(FullDiskAccessSettings.url)
    }
}
