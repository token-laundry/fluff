import AppKit
import FluffKit
import SwiftUI

/// The menu bar item: a ring gauge and a popover with the disk state. Section 10 of
/// docs/design.md, Menu bar. Nothing can be cleaned from here.
struct MenuBarScene: Scene {
    let model: AppModel
    let controller: MenuBarController

    init(model: AppModel, controller: MenuBarController) {
        self.model = model
        self.controller = controller
        // The scene is built once at launch, before any window exists, so the background
        // work also runs when the app was opened at login and the window stays closed.
        controller.start(model: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopover()
                .environment(model)
                .environment(controller)
        } label: {
            MenuBarGaugeLabel(summary: controller.summary(for: model))
        }
        .menuBarExtraStyle(.window)
    }
}

/// The gauge in the menu bar, the same dryer drum as the app icon.
private struct MenuBarGaugeLabel: View {
    let summary: MenuBarSummary?

    var body: some View {
        if let summary {
            Image(nsImage: MenuBarGaugeImage.make(fraction: summary.usedFraction, level: summary.level))
                .accessibilityLabel(summary.accessibilityLabel)
        } else {
            Image(systemName: "circle.dashed")
                .accessibilityLabel("Fluff. Reading disk health.")
        }
    }
}

/// Draws the drum for the menu bar: the door ring is the gauge, the dots are the perforations.
/// SwiftUI shapes do not render in a `MenuBarExtra` label, an image does.
enum MenuBarGaugeImage {
    /// A ring whose arc fills clockwise from the top with the used share of the disk.
    /// Healthy is a template image that follows the menu bar color. Tight and Critical are
    /// drawn in orange and red, and Critical swaps the three perforations for one solid
    /// center dot, so the state does not depend on color alone.
    static func make(fraction: Double, level: MenuBarSummary.Level) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let color: NSColor =
            switch level {
            case .healthy: .black
            case .tight: .systemOrange
            case .critical: .systemRed
            }
        let image = NSImage(size: size, flipped: false) { rect in
            let lineWidth: CGFloat = 2.5
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius = (min(rect.width, rect.height) - lineWidth) / 2 - 1

            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = lineWidth
            color.withAlphaComponent(0.3).setStroke()
            track.stroke()

            let clamped = min(max(fraction, 0), 1)
            if clamped > 0 {
                let arc = NSBezierPath()
                arc.appendArc(
                    withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * clamped, clockwise: true)
                arc.lineWidth = lineWidth
                arc.lineCapStyle = .round
                color.setStroke()
                arc.stroke()
            }
            color.setFill()
            if level == .critical {
                NSBezierPath(ovalIn: NSRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)).fill()
            } else {
                for degrees in [90.0, 210.0, 330.0] {
                    let angle = degrees * .pi / 180
                    let hole = NSPoint(x: center.x + 2.4 * cos(angle), y: center.y + 2.4 * sin(angle))
                    NSBezierPath(ovalIn: NSRect(x: hole.x - 0.9, y: hole.y - 0.9, width: 1.8, height: 1.8)).fill()
                }
            }
            return true
        }
        image.isTemplate = level == .healthy
        return image
    }
}

/// The popover: state, free space, safe total, top grower and a button that opens the main window.
struct MenuBarPopover: View {
    @Environment(AppModel.self) private var model
    @Environment(MenuBarController.self) private var controller
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let summary = controller.summary(for: model) {
                content(summary)
            } else {
                Text(model.healthState == .loading ? "Reading disk health." : "Disk health is not available.")
                    .foregroundStyle(.secondary)
            }
            if let update = controller.availableUpdate {
                Button("Fluff \(update.version.description) is available") { NSWorkspace.shared.open(update.page) }
                    .buttonStyle(.link)
                    .help("Open the release page")
            }
            Divider()
            HStack {
                Button("Quit Fluff") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                    .help("Quit Fluff and remove it from the menu bar")
                Spacer()
                Button("Open Fluff") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    @ViewBuilder
    private func content(_ summary: MenuBarSummary) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: MenuBarGaugeImage.make(fraction: summary.usedFraction, level: summary.level))
                .resizable()
                .renderingMode(summary.level == .healthy ? .template : .original)
                .frame(width: 36, height: 36)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.stateTitle)
                    .font(.headline)
                    .foregroundStyle(summary.level.tone.text)
                Text(summary.freeText)
                    .font(.subheadline)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)

        // Lines wrap instead of truncating: a rule name can be long.
        VStack(alignment: .leading, spacing: 6) {
            line(summary.safeText ?? "Scan in Fluff to see what is safe to clean", "checkmark.shield")
            if let grower = summary.topGrowerText {
                line(grower, "arrow.up.right")
            }
            if model.isFakeData {
                line("Sample data", "testtube.2")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

extension MenuBarPopover {
    private func line(_ text: String, _ systemImage: String) -> some View {
        Label {
            Text(text)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
        }
    }
}

extension MenuBarSummary.Level {
    /// Same colors as the state badge on the Overview.
    var tone: BadgeTone {
        switch self {
        case .healthy: .green
        case .tight: .orange
        case .critical: .red
        }
    }

    var color: Color { tone.color }
}

#Preview {
    MenuBarPopover()
        .environment(AppModel.preview())
        .environment(MenuBarController())
}
