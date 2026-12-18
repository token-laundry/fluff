import FluffKit
import SwiftUI

/// Findings grouped by tier with their checkboxes, a footer with the running total, and the
/// one button that opens the confirmation sheet. Layout in section 10 of docs/design.md.
/// The sheet itself is presented by `MainWindow`, which Explore shares.
///
/// All state and every decision live in `CleanUpViewModel`. Nothing here can start a cleanup:
/// the only destructive button is on `CleanUpSheet`.
struct CleanUpScreen: View {
    @Environment(AppModel.self) private var model
    /// Ids of the findings whose details are open.
    @State private var expanded: Set<String> = []
    /// The finding the user is about to ignore, while the question is up.
    @State private var ignoreCandidate: Finding?
    /// The finding whose prompt for an AI assistant is on screen.
    @State private var assistantFinding: Finding?

    var body: some View {
        let cleanUp = model.cleanUp
        return Group {
            if !cleanUp.findings.isEmpty {
                content(cleanUp)
            } else if let reason = scanUnavailableReason(model) {
                unavailable(reason)
            } else if model.services.matcher == nil {
                unavailable("Cleanup rules are not available in this build yet.")
            } else {
                unavailable("Nothing to clean up. The last scan found nothing the rules cover.")
            }
        }
        // Apps are started and quit while the list is open, so ask again when it comes back.
        .onAppear { cleanUp.refreshBlockers() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            cleanUp.refreshBlockers()
        }
        .sheet(isPresented: Binding(get: { assistantFinding != nil }, set: { if !$0 { assistantFinding = nil } })) {
            if let finding = assistantFinding {
                AssistantPromptSheet(
                    subject: finding.rule.name,
                    prompt: AssistantPrompt.text(
                        for: finding, home: cleanUp.home,
                        grownBytes: model.health?.topGrowers.first { $0.id == finding.rule.id }?.grownBytes))
            }
        }
        .confirmationDialog(
            ignoreCandidate.map { "Never suggest \($0.rule.name)?" } ?? "",
            isPresented: Binding(get: { ignoreCandidate != nil }, set: { if !$0 { ignoreCandidate = nil } }),
            presenting: ignoreCandidate
        ) { finding in
            Button("Never suggest this") { cleanUp.ignore(finding) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The rule is added to ignore.json and stops showing up in scans. Nothing is removed. Edit that file to bring it back.")
        }
        .alert(
            "Could not ignore the rule",
            isPresented: Binding(get: { cleanUp.ignoreError != nil }, set: { if !$0 { cleanUp.clearIgnoreError() } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(cleanUp.ignoreError ?? "")
        }
    }

    // MARK: Parts

    private func content(_ cleanUp: CleanUpViewModel) -> some View {
        VStack(spacing: 0) {
            filterBar(cleanUp)
            Divider()
            list(cleanUp)
            Divider()
            footer(cleanUp)
        }
    }

    private func filterBar(_ cleanUp: CleanUpViewModel) -> some View {
        @Bindable var cleanUp = cleanUp
        return HStack(spacing: 12) {
            Picker("Show", selection: $cleanUp.tierFilter) {
                Text("All").tag(Tier?.none)
                ForEach(CleanUpList.tiers, id: \.self) { tier in
                    Text(tier.title).tag(Tier?.some(tier))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("Show tier")
            Spacer(minLength: 0)
            if model.isScanning {
                Text("Scanning. The list is from the last scan.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .barColumn()
    }

    @ViewBuilder
    private func list(_ cleanUp: CleanUpViewModel) -> some View {
        let groups = cleanUp.groups
        if groups.isEmpty {
            ContentUnavailableView {
                Label("Nothing in this tier", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("The last scan has no \(cleanUp.tierFilter?.title ?? "") findings. Choose All to see the rest.")
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.findings) { finding in
                                CleanUpRow(
                                    finding: finding,
                                    home: cleanUp.home,
                                    isSelected: Binding(
                                        get: { cleanUp.blocker(for: finding) == nil && cleanUp.isSelected(finding) },
                                        set: { cleanUp.setSelected(finding, $0) }
                                    ),
                                    isExpanded: Binding(
                                        get: { expanded.contains(finding.id) },
                                        set: { open in
                                            if open { expanded.insert(finding.id) } else { expanded.remove(finding.id) }
                                        }
                                    ),
                                    onIgnore: { ignoreCandidate = finding },
                                    onAskAssistant: { assistantFinding = finding },
                                    blocker: cleanUp.blocker(for: finding),
                                    isPartlySelected: cleanUp.isPartlySelected(finding),
                                    pathSelection: cleanUp.canPickPaths(finding)
                                        ? { item in
                                            Binding(
                                                get: { cleanUp.isSelected(item, in: finding) },
                                                set: { cleanUp.setSelected(item, in: finding, $0) }
                                            )
                                        } : nil
                                )
                                .contentColumn()
                                .padding(.horizontal, Layout.contentPadding)
                                Divider()
                                    .contentColumn()
                                    .padding(.horizontal, Layout.contentPadding)
                            }
                        } header: {
                            groupHeader(group, cleanUp)
                        }
                    }
                    if !model.unavailableRules.isEmpty {
                        notChecked(model.unavailableRules)
                            .contentColumn()
                            .padding(.horizontal, Layout.contentPadding)
                            .padding(.vertical, 12)
                    }
                }
            }
            // A new scroll view per filter, so the list starts at its top. Kept across a filter
            // change, the scroll view holds an offset from the longer list, and a shorter list
            // is then drawn out of sight until the user scrolls.
            .id(cleanUp.tierFilter)
        }
    }

    /// Rules the scan could not get an answer for. Without this they look like "nothing found".
    private func notChecked(_ rules: [UnavailableRule]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Not checked")
            ForEach(CleanUpText.notCheckedLines(rules), id: \.self) { line in
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func groupHeader(_ group: CleanUpGroup, _ cleanUp: CleanUpViewModel) -> some View {
        let allSelected = cleanUp.isAllSelected(group)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            SectionTitle(group.tier.title)
            Text("\(CleanUpText.count(group.findings.count, "finding")), \(ByteFormat.string(group.bytes))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(allSelected ? "Deselect all" : "Select all") {
                cleanUp.setAll(in: group, selected: !allSelected)
            }
            .buttonStyle(.link)
            .fixedSize()
            .accessibilityLabel("\(allSelected ? "Deselect" : "Select") all \(group.tier.title) findings")
        }
        .barColumn(vertical: 8)
        .background(.bar)
        .accessibilityElement(children: .contain)
    }

    private func footer(_ cleanUp: CleanUpViewModel) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(CleanUpText.selectionSummary(cleanUp.totals))
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                if !cleanUp.canClean {
                    Text("Cleaning is not available in this build yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if cleanUp.scanIsTooOld {
                    Text("This scan is more than a day old. Scan again before cleaning.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else if let note = CleanUpText.actionCountNote(
                    findingCount: cleanUp.totals.count, actionCount: cleanUp.plannedActionCount)
                {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button(CleanUpText.reviewButtonTitle(actionCount: cleanUp.plannedActionCount)) {
                cleanUp.review()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!cleanUp.canReview)
            .fixedSize()
            .help("Shows every path and command before anything is removed")
        }
        .barColumn(vertical: 12)
        .background(.bar)
    }

    private func unavailable(_ reason: String) -> some View {
        ContentUnavailableView {
            Label(SidebarItem.cleanUp.title, systemImage: SidebarItem.cleanUp.systemImage)
        } description: {
            Text(reason)
        }
    }
}

/// Shared empty state for screens that need a finished scan.
@MainActor
func scanUnavailableReason(_ model: AppModel) -> String? {
    switch model.scanState {
    case .unavailable: "Scanning is not available in this build yet."
    case .idle: "Nothing scanned yet. Click Scan to start."
    case .scanning: "Scanning."
    case .failed(let message): "The scan failed. \(message)"
    case .finished: nil
    }
}

#Preview {
    CleanUpScreen()
        .environment(AppModel.preview())
        .frame(width: 900, height: 600)
}
