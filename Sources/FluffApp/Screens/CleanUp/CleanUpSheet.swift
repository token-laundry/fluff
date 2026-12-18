import FluffKit
import SwiftUI

/// The confirmation sheet, then the progress of the run, then its results.
///
/// It lists every action of the plan with its method and its exact target, and holds the only
/// destructive button in the app. The button calls `CleanUpViewModel.confirm()`, which runs
/// the plan shown here and nothing else.
struct CleanUpSheet: View {
    let cleanUp: CleanUpViewModel
    /// Content size of the window the sheet hangs from. The sheet takes about two thirds of
    /// it, so a larger window shows more actions without scrolling.
    var windowSize = CGSize(width: Layout.minWindowWidth, height: Layout.minWindowHeight)

    private var sheetWidth: CGFloat {
        Layout.sheetLength(window: windowSize.width, minimum: 520, maximum: 900)
    }

    private var sheetHeight: CGFloat {
        Layout.sheetLength(window: windowSize.height, minimum: 420, maximum: 800, margin: Layout.sheetMargin)
    }

    var body: some View {
        VStack(spacing: 0) {
            switch cleanUp.phase {
            case .confirming:
                if let confirmation = cleanUp.confirmation {
                    confirming(confirmation)
                }
            case .running:
                running
            case .finished:
                if let outcome = cleanUp.outcome {
                    finished(outcome)
                }
            case .choosing:
                EmptyView()
            }
        }
        .frame(width: sheetWidth, height: sheetHeight)
        .interactiveDismissDisabled(cleanUp.phase == .running)
    }

    // MARK: Confirming

    private func confirming(_ confirmation: CleanUpConfirmation) -> some View {
        let count = confirmation.plan.actions.count
        return VStack(spacing: 0) {
            header(
                CleanUpText.reviewTitle(actionCount: count, findingCount: confirmation.findingCount),
                "About \(ByteFormat.string(confirmation.estimatedBytes)), by the sizes of the last scan.",
                CleanUpText.scopeNote(hasCommand: confirmation.included.contains { $0.methodTitle == "Command" })
                    + (confirmation.rows.count > 1 ? " Untick what should stay." : "")
            )
            if confirmation.rows.count > 1 {
                HStack {
                    Text("\(count) of \(CleanUpText.count(confirmation.rows.count, "action")) ticked")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 8)
                    Button(confirmation.allIncluded ? "Deselect all" : "Select all") {
                        cleanUp.setAllIncluded(!confirmation.allIncluded)
                    }
                    .buttonStyle(.link)
                    .keyboardShortcut("a", modifiers: .command)
                    .help(confirmation.allIncluded ? "Untick every action" : "Tick every action")
                }
                .font(.callout)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(confirmation.groups) { group in
                        Section {
                            ForEach(group.rows) { row in
                                CleanUpActionRow(
                                    row: row, status: nil,
                                    isIncluded: Binding(
                                        get: { cleanUp.confirmation?.isIncluded(row) ?? false },
                                        set: { cleanUp.setIncluded(row, $0) }
                                    ))
                                Divider().padding(.horizontal, 20)
                            }
                        } header: {
                            groupHeader(group, confirmation)
                        }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if !confirmation.unavailableRuleNames.isEmpty {
                    Label(
                        "Left out, because the tool is not installed or there is nothing to remove: "
                            + confirmation.unavailableRuleNames.joined(separator: ", "),
                        systemImage: "info.circle"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if confirmation.requiresDataLossAcknowledgement {
                    // Repeated here, so the warning is on screen even when its row is scrolled away.
                    Label(
                        "Loses data for good: " + confirmation.dataLossRuleNames.joined(separator: ", "),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    Toggle(
                        CleanUpText.dataLossAcknowledgement,
                        isOn: Binding(
                            get: { cleanUp.confirmation?.acknowledgedDataLoss ?? false },
                            set: { cleanUp.setAcknowledgedDataLoss($0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                }
                HStack {
                    Spacer(minLength: 0)
                    Button("Cancel", role: .cancel) { cleanUp.cancelReview() }
                        .keyboardShortcut(.cancelAction)
                    // Not the default button on purpose: Return must never start a cleanup.
                    Button(
                        CleanUpText.runButtonTitle(methods: confirmation.methods, actionCount: count),
                        role: .destructive
                    ) { cleanUp.confirm() }
                        .disabled(!cleanUp.canConfirm)
                        .help(
                            count == 0
                                ? "Nothing is ticked"
                                : confirmation.requiresDataLossAcknowledgement && !confirmation.acknowledgedDataLoss
                                    ? "Tick the box first" : "Removes what is ticked above"
                        )
                }
            }
            .padding(20)
        }
    }

    /// Stays at the top of the list while its rows scroll, so a long plan keeps its bearings.
    private func groupHeader(_ group: CleanUpActionGroup, _ confirmation: CleanUpConfirmation) -> some View {
        let ticked = group.rows.filter(confirmation.isIncluded)
        let bytes = ticked.reduce(Int64(0)) { $0 + $1.action.estimatedBytes }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            if group.isDataLoss {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
            }
            Text(group.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(group.isDataLoss ? .red : .primary)
            Spacer(minLength: 8)
            Text(
                ticked.count == group.rows.count
                    ? "\(CleanUpText.count(ticked.count, "action")), about \(ByteFormat.string(bytes))"
                    : "\(ticked.count) of \(CleanUpText.count(group.rows.count, "action")), about \(ByteFormat.string(bytes))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Running

    private var running: some View {
        let total = cleanUp.confirmation?.plan.actions.count ?? 0
        let done = min(cleanUp.completedCount, total)
        return VStack(spacing: 16) {
            Spacer(minLength: 0)
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .accessibilityLabel("Cleanup progress")
                .accessibilityValue("\(done) of \(total) actions")
            Text("\(done) of \(CleanUpText.count(total, "action")) done")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Stop") { cleanUp.stop() }
                .help("Stops before the next action. What is already done stays done.")
            Spacer(minLength: 0)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Finished

    private func finished(_ outcome: CleanUpOutcome) -> some View {
        let problems = outcome.problemCount
        let summary = problems == 0
            ? "\(CleanUpText.count(outcome.doneCount, "action")) done."
            : "\(outcome.doneCount) done, \(problems) not done. See each line below."
        return VStack(spacing: 0) {
            header("Cleanup finished", summary)
            HStack(alignment: .top, spacing: 12) {
                total(
                    "Freed now",
                    outcome.freedNow.map(ByteFormat.string) ?? "Not measured",
                    "Growth of free space on the disk during the run"
                )
                total(
                    "In Trash",
                    ByteFormat.string(outcome.movedToTrash),
                    "Freed when you empty the Trash"
                )
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(outcome.rows) { row in
                        CleanUpActionRow(row: row.row, status: .init(text: row.text, succeeded: row.succeeded))
                        Divider().padding(.horizontal, 20)
                    }
                }
            }
            Divider()
            HStack {
                if outcome.rows.contains(where: { $0.text.contains(TrashFailure.permissionDenied) }) {
                    Button("Open Full Disk Access Settings") { NSWorkspace.shared.open(FullDiskAccessSettings.url) }
                }
                Spacer(minLength: 0)
                Button("Done") { cleanUp.dismissResults() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
    }

    // MARK: Shared

    /// Title and one or two short lines below it. Each line is a sentence of its own, so a
    /// narrow sheet never breaks one in the middle.
    private func header(_ title: String, _ lines: String...) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
    }

    private func total(_ title: String, _ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

/// One action on the sheet: method, rule, exact target and size. Before the run it carries the
/// data loss text, after the run how the action ended.
struct CleanUpActionRow: View {
    struct Status {
        let text: String
        let succeeded: Bool
    }

    let row: CleanUpPlanRow
    let status: Status?
    /// The checkbox of the row on the confirmation sheet. Nil in the results.
    var isIncluded: Binding<Bool>? = nil

    private var dimmed: Bool { isIncluded.map { !$0.wrappedValue } ?? false }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let isIncluded {
                Toggle(isOn: isIncluded) { Text(row.target) }
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .accessibilityLabel("Include \(row.target)")
            }
            if let status {
                Image(systemName: status.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(status.succeeded ? .green : .orange)
                    .frame(width: 18)
                    .accessibilityLabel(status.succeeded ? "Done" : "Not done")
            }
            VStack(alignment: .leading, spacing: 3) {
                if dimmed {
                    Text("Left out. It stays where it is.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.methodTitle)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .fixedSize()
                        .accessibilityLabel("Method: \(row.methodTitle)")
                    Text(row.ruleName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // After a run this is still the size the scan saw, not what the action freed.
                    Text((status == nil ? "" : "est. ") + ByteFormat.string(row.action.estimatedBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .help(status == nil ? "Size in the last scan" : "Size in the last scan. The totals above are measured.")
                }
                Text(row.target)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.target)
                    .textSelection(.enabled)
                if status == nil, let note = row.note {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let status {
                    Text(status.text)
                        .font(.callout)
                        .foregroundStyle(status.succeeded ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !dimmed, let dataLoss = row.dataLoss {
                    Label(dataLoss, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(dimmed ? 0.55 : 1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Confirmation") {
    let model = AppModel.preview()
    return CleanUpScreen()
        .environment(model)
        .frame(width: 900, height: 600)
}
