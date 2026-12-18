import FluffKit
import SwiftUI

/// The sidebar: the five sections, what can be cleaned next to Clean up, and the disk at the bottom.
struct Sidebar: View {
    @Environment(AppModel.self) private var model
    /// Shows the Command-number hints while Command is held.
    @State private var keys = ModifierKeys()

    private var collapsed: Bool { model.settings.sidebarCollapsed }

    var body: some View {
        @Bindable var model = model
        List(SidebarItem.allCases, selection: $model.selection) { item in
            Group {
                if collapsed { railRow(item) } else { fullRow(item) }
            }
            .tag(item)
        }
        .onAppear { keys.start() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarDiskCard(collapsed: collapsed)
                .padding(collapsed ? 8 : 10)
        }
        .toolbar(removing: .sidebarToggle)
        .navigationSplitViewColumnWidth(
            min: collapsed ? Layout.sidebarRailWidth : 200,
            ideal: collapsed ? Layout.sidebarRailWidth : 220,
            max: collapsed ? Layout.sidebarRailWidth : 280)
    }

    private func fullRow(_ item: SidebarItem) -> some View {
        HStack(spacing: 6) {
            Label(item.title, systemImage: item.systemImage)
            Spacer(minLength: 4)
            if keys.commandHeld {
                ShortcutHint(key: item.keyEquivalent)
            } else if item == .cleanUp, safeBytes > 0 {
                Text(ByteFormat.string(safeBytes))
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Tier.safe.color.opacity(0.18), in: Capsule())
                    .foregroundStyle(Tier.safe.color)
                    .accessibilityLabel("\(ByteFormat.string(safeBytes)) safe to clean")
            }
        }
    }

    /// The row of the collapsed sidebar: a larger icon and no text. The name is in the
    /// tooltip and is what VoiceOver reads.
    private func railRow(_ item: SidebarItem) -> some View {
        let name = item == .cleanUp && safeBytes > 0
            ? "\(item.title), \(ByteFormat.string(safeBytes)) safe to clean" : item.title
        return Image(systemName: item.systemImage)
            .font(.title2)
            .frame(maxWidth: .infinity, minHeight: 34)
            .overlay(alignment: .bottomTrailing) {
                if keys.commandHeld {
                    Text(String(item.keyEquivalent))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 3)
                        .background(.background, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .help(name)
            .accessibilityLabel(name)
    }

    /// What the Safe tier would give back, the same number as on Overview.
    private var safeBytes: Int64 {
        model.reclaimableFindings.filter { $0.rule.tier == .safe }.reduce(0) { $0 + $1.bytes }
    }
}

/// The shortcut of a sidebar row, shown while Command is held: the Command sign and the number.
/// Decoration only. VoiceOver reads the shortcut from the View menu.
struct ShortcutHint: View {
    let key: Character

    var body: some View {
        Text("\u{2318}\(String(key))")
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

/// The disk at a glance, on every screen: how full, how much is free, and when it was last scanned.
private struct SidebarDiskCard: View {
    @Environment(AppModel.self) private var model
    @State private var volumeName = OverviewScreen.fallbackVolumeName
    /// Only the usage ring, for the collapsed sidebar.
    var collapsed = false

    var body: some View {
        if collapsed { ring } else { card }
    }

    /// The ring alone. Everything the card says is in its tooltip and its VoiceOver label.
    @ViewBuilder
    private var ring: some View {
        if let health = model.health {
            let summary =
                "\(volumeName), \(stateLine(health)), \(ByteFormat.string(health.free)) free of \(ByteFormat.string(health.total))"
            VStack(spacing: 6) {
                UsageRing(used: usedFraction(health), color: health.state.color)
                    .frame(width: 40, height: 40)
                if model.isScanning {
                    ProgressView().controlSize(.mini).accessibilityLabel("Scanning")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .help(summary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.isScanning ? "\(summary), scanning" : summary)
            .task { volumeName = OverviewScreen.readVolumeName(fake: model.isFakeData) }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let health = model.health {
                HStack(spacing: 10) {
                    UsageRing(used: usedFraction(health), color: health.state.color)
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(volumeName)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        Text("\(ByteFormat.string(health.free)) free")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    "\(volumeName), \(health.state.title), \(ByteFormat.string(health.free)) free of \(ByteFormat.string(health.total))")
                HStack(spacing: 5) {
                    Circle().fill(health.state.color).frame(width: 6, height: 6)
                    Text(stateLine(health))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .accessibilityHidden(true)
                Divider()
            }
            scanLine
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task { volumeName = OverviewScreen.readVolumeName(fake: model.isFakeData) }
    }

    @ViewBuilder
    private var scanLine: some View {
        if model.isScanning {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Scanning")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if let tree = model.tree {
            Label("Scanned \(tree.scannedAt.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            Label("Not scanned yet", systemImage: "circle.dashed")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func usedFraction(_ health: HealthReport) -> Double {
        guard health.total > 0 else { return 0 }
        return min(1, max(0, 1 - Double(health.free) / Double(health.total)))
    }

    private func stateLine(_ health: HealthReport) -> String {
        if let days = health.forecastDays { return "\(health.state.title), full in about \(days) days" }
        return health.state.title
    }
}

/// A ring filled by the used share of the disk, with that share in the middle.
private struct UsageRing: View {
    let used: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 5)
            Circle()
                .trim(from: 0, to: used)
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((used * 100).rounded()))")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .accessibilityHidden(true)
    }
}
