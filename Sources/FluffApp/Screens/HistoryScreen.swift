import FluffKit
import SwiftUI

/// Free space over time, reclaimable space by category, and the log of what the app did,
/// with Put Back for items that are still in the Trash. Section 10 of docs/design.md.
struct HistoryScreen: View {
    @Environment(AppModel.self) private var model
    @State private var history: HistoryModel?
    @State private var range: HistoryRange = .quarter

    /// Used instead of the provider for this launch. For previews.
    var provider: (any HistoryProviding)?

    /// From this content width up the two charts sit side by side.
    private static let wideLayoutWidth: CGFloat = 900

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                Group {
                    if let history, history.isLoaded {
                        content(history, wide: proxy.size.width >= Self.wideLayoutWidth)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).accessibilityHidden(true)
                            Text("Reading history.").foregroundStyle(.secondary)
                        }
                    }
                }
                .contentColumn()
                .padding(Layout.contentPadding)
            }
        }
        // The health report adds today's sample, so read again when it arrives.
        .task(id: model.healthState) {
            if history == nil {
                history = HistoryModel(provider: provider ?? Self.provider(fake: model.isFakeData))
            }
            await history?.load()
        }
    }

    private static func provider(fake: Bool) -> any HistoryProviding {
        fake ? HistoryFakeProvider.shared : HistoryLiveProvider()
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ history: HistoryModel, wide: Bool) -> some View {
        @Bindable var history = history
        let samples = HistoryCharts.window(history.samples, range: range, today: HistoryDay.string(for: .now))
        let free = HistoryFreeChart(
            points: HistoryCharts.freePoints(samples),
            tightThreshold: model.health.flatMap { HistoryCharts.tightThreshold(total: $0.total) }
        )
        let categories = HistoryCategoryChart(points: history.categoryPoints(samples))

        VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
            VStack(alignment: .leading, spacing: 14) {
                // One picker above both charts, in every layout: it drives both.
                HStack(spacing: 10) {
                    Text("Charts show the last")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    rangePicker
                    Spacer(minLength: 0)
                }
                if wide {
                    HStack(alignment: .top, spacing: Layout.sectionSpacing) {
                        section("Free space", error: history.samplesError) { free }
                        section("What the rules found", error: nil) { categories }
                    }
                } else {
                    VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
                        section("Free space", error: history.samplesError) { free }
                        section("What the rules found", error: nil) { categories }
                    }
                }
            }
            section("What Fluff did", error: history.actionsError) {
                if history.groups.isEmpty {
                    HistoryEmptyNote(
                        symbol: "list.bullet.rectangle",
                        title: "No cleanups yet",
                        text: "Everything Fluff deletes, moves to the Trash or puts back is listed here."
                    )
                    .frame(minHeight: 140)
                } else {
                    HistoryActionList(
                        groups: history.groups,
                        failures: history.rowFailures,
                        restoringID: history.restoringID,
                        askRestore: { history.pendingRestore = $0 }
                    )
                }
            }
        }
        .confirmationDialog(
            history.pendingRestore.map { "Put \($0.title) back?" } ?? "",
            isPresented: Binding(
                get: { history.pendingRestore != nil },
                set: { if !$0 { history.pendingRestore = nil } }
            ),
            presenting: history.pendingRestore
        ) { row in
            Button("Put Back") {
                Task {
                    await history.restore(row)
                    await model.refreshHealthAfterChange()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text(HistoryActions.restoreQuestion(row))
        }
        .alert(
            history.restoreFailure?.title ?? "",
            isPresented: Binding(
                get: { history.restoreFailure != nil },
                set: { if !$0 { history.restoreFailure = nil } }
            ),
            presenting: history.restoreFailure
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failure.message)
        }
    }

    private var rangePicker: some View {
        Picker("Time range", selection: $range) {
            ForEach(HistoryRange.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel("Time range of the charts")
    }

    private func section(
        _ title: String,
        error: String?,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: Layout.titleSpacing) {
            SectionTitle(title)
            if let error {
                Text("Could not be read. \(error)")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Sample data") {
    HistoryScreen()
        .environment(AppModel.preview())
        .frame(width: 900, height: 900)
}

#Preview("Empty") {
    HistoryScreen(provider: HistoryFakeProvider(empty: true))
        .environment(AppModel.preview())
        .frame(width: 900, height: 700)
}
