import AppKit
import Observation

/// Whether the Command key is held while the app is in front, so the sidebar can show its
/// Command-number hints. Only modifier changes are watched, never typed keys.
@MainActor
@Observable
final class ModifierKeys {
    private(set) var commandHeld = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// Starts watching. Safe to call again.
    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let held = Self.isCommandAlone(event.modifierFlags)
            MainActor.assumeIsolated { self?.commandHeld = held }
            return event
        }
        // The key can be released while another app is in front, and that event never arrives.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.commandHeld = false }
        }
    }

    /// True for Command without Shift, Option or Control: those belong to other shortcuts.
    nonisolated static func isCommandAlone(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.command, .shift, .option, .control]) == .command
    }
}
