import AppKit
import FluffKit
import SwiftUI

/// Exact duplicates: a search that runs only when its button is pressed, then the groups with
/// a checkbox per copy. Nothing is ticked for the user.
struct DuplicatesView: View {
    let files: FilesViewModel

    var body: some View {
        switch files.duplicateState {
        case .idle:
            start(failure: nil)
        case .failed(let message):
            start(failure: message)
        case .searching(let progress):
            searching(progress)
        case .finished:
            if files.duplicateGroups.isEmpty {
                nothingFound
            } else {
                results
            }
        }
    }

    // MARK: Before and during the search

    private func start(failure: String?) -> some View {
        ContentUnavailableView {
            Label("Find duplicate files", systemImage: "doc.on.doc")
        } description: {
            VStack(spacing: 6) {
                if let failure {
                    Text("The search failed. \(failure)").foregroundStyle(.orange)
                }
                Text(
                    "Compares the content of the files the last scan listed, from \(ByteFormat.string(DuplicateFinder.minimumBytes)) up. It reads the files, so it can take a while and only runs when you start it. Nothing is selected or removed for you.")
            }
        } actions: {
            searchButton("Find Duplicates")
                .keyboardShortcut(.defaultAction)
        }
    }

    private func searchButton(_ title: String) -> some View {
        Button(title) { files.startDuplicateSearch() }
            .disabled(files.searchUnavailableReason != nil)
            .help(files.searchUnavailableReason ?? "Reads and compares file contents. Nothing is changed.")
    }

    private func searching(_ progress: DuplicateProgress?) -> some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            if let progress, progress.totalBytes > 0 {
                ProgressView(value: Double(min(progress.bytesHashed, progress.totalBytes)), total: Double(progress.totalBytes))
                    .frame(maxWidth: 420)
                    .accessibilityLabel("Duplicate search progress")
                    .accessibilityValue(progressText(progress))
                Text(progressText(progress))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Duplicate search progress")
                Text(progress == nil ? "Collecting files of the same size" : "No two files share a size")
                    .foregroundStyle(.secondary)
            }
            Button("Cancel") { files.cancelDuplicateSearch() }
                .keyboardShortcut(.cancelAction)
                .help("Stops the search. Nothing was changed.")
            Spacer(minLength: 0)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func progressText(_ progress: DuplicateProgress) -> String {
        "\(progress.filesHashed) of \(CleanUpText.count(progress.totalFiles, "file")), \(ByteFormat.string(progress.bytesHashed)) of \(ByteFormat.string(progress.totalBytes))"
    }

    private var nothingFound: some View {
        VStack(spacing: 0) {
            ContentUnavailableView {
                Label("No duplicates found", systemImage: "checkmark.circle")
            } description: {
                Text("No two files of the last scan hold the same content.")
            } actions: {
                searchButton("Search Again")
            }
            if !files.duplicateSkipped.isEmpty {
                SkippedFilesNote(skipped: files.duplicateSkipped, home: files.home)
                    .contentColumn()
                    .padding(Layout.contentPadding)
            }
        }
    }

    // MARK: Results

    private var results: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let notice = files.duplicateNotice {
                noticeBar(notice)
                Divider()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(files.duplicateGroups) { group in
                        Section {
                            ForEach(group.copies) { copy in
                                DuplicateCopyRow(files: files, group: group, copy: copy)
                                    .contentColumn()
                                    .padding(.horizontal, Layout.contentPadding)
                                Divider()
                                    .contentColumn()
                                    .padding(.horizontal, Layout.contentPadding)
                            }
                        } header: {
                            groupHeader(group)
                        }
                    }
                    if !files.duplicateSkipped.isEmpty {
                        SkippedFilesNote(skipped: files.duplicateSkipped, home: files.home)
                            .contentColumn()
                            .padding(.horizontal, Layout.contentPadding)
                            .padding(.vertical, 12)
                    }
                }
            }
            Divider()
            footer
        }
    }

    private var header: some View {
        let keepReason = files.keepUnavailableReason
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(CleanUpText.count(files.duplicateGroups.count, "group")), up to \(ByteFormat.string(files.duplicateReclaimableBytes))")
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                Text("An upper bound. Copies that share their storage on disk free less.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .help("Each group counts every copy but one. APFS clones share their blocks, so removing a clone can free far less than its size.")
            Spacer(minLength: 8)
            Button("Keep Newest in All") { files.keepAll(.keepNewest) }
                .disabled(keepReason != nil)
                .help(keepReason ?? "In every group, ticks all copies but the one modified last. View only copies stay unticked.")
            Button("Keep Oldest in All") { files.keepAll(.keepOldest) }
                .disabled(keepReason != nil)
                .help(keepReason ?? "In every group, ticks all copies but the one modified first. View only copies stay unticked.")
            Button("Untick All") { files.clearTicks() }
                .disabled(files.ticked.isEmpty)
                .help("Clears every tick")
            searchButton("Search Again")
        }
        .barColumn(vertical: 8)
    }

    private func noticeBar(_ notice: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(notice, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Dismiss") { files.dismissDuplicateNotice() }
                .buttonStyle(.link)
        }
        .barColumn(vertical: 8)
    }

    private func groupHeader(_ group: DuplicateGroup) -> some View {
        let name = group.copies.first?.url.lastPathComponent ?? ""
        let keepReason = files.keepUnavailableReason
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            Text(
                "\(group.copies.count) copies, \(ByteFormat.string(group.logicalBytes)) each, up to \(ByteFormat.string(group.reclaimableBytes))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Keep Newest") { files.keep(.keepNewest, in: group) }
                .disabled(keepReason != nil)
                .help(keepReason ?? "Ticks every copy of this group but the one modified last")
                .accessibilityLabel("Keep newest copy of \(name)")
            Button("Keep Oldest") { files.keep(.keepOldest, in: group) }
                .disabled(keepReason != nil)
                .help(keepReason ?? "Ticks every copy of this group but the one modified first")
                .accessibilityLabel("Keep oldest copy of \(name)")
        }
        .buttonStyle(.link)
        .barColumn(vertical: 8)
        .background(.bar)
        .accessibilityElement(children: .contain)
    }

    private var footer: some View {
        let reason = files.duplicateTrashUnavailableReason
        let count = files.ticked.count
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(count == 0 ? "Nothing ticked" : "\(CleanUpText.count(count, "file")) ticked, up to \(ByteFormat.string(files.tickedBytes))")
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                Text(footerNote(count: count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if files.isPreparingReview {
                ProgressView().controlSize(.small).accessibilityLabel("Comparing the ticked files with the disk")
            }
            Button("Move to Trash", systemImage: "trash") {
                Task { await files.reviewDuplicateTrash() }
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(reason != nil)
            .fixedSize()
            .help(reason ?? "Checks that the ticked files did not change, asks, then moves them to the Trash (Command-Delete). Put them back from History.")
            .accessibilityHint(reason ?? "Opens the confirmation sheet. Nothing is moved before you confirm.")
        }
        .barColumn(vertical: 12)
        .background(.bar)
    }

    private func footerNote(count: Int) -> String {
        if !files.removalEnabled { return FilesText.sampleData }
        if files.isChecking { return "Checking which files may be moved to the Trash." }
        if files.cleanUp.scanIsTooOld { return "This scan is more than a day old. Scan again before removing anything." }
        return count == 0
            ? "Tick the copies you do not need. One copy of every group always stays."
            : "Ticked files go to the Trash after you confirm. One copy of every group stays."
    }
}

/// One copy of a group: checkbox, where it is, when it was modified, its size, and Reveal.
private struct DuplicateCopyRow: View {
    let files: FilesViewModel
    let group: DuplicateGroup
    let copy: DuplicateCopy

    var body: some View {
        let blocked = files.tickBlockedReason(copy, in: group)
        let path = CleanUpText.displayPath(copy.url, home: files.home)
        let revealReason = filesUnavailableReason(copy.url, files: files)
        HStack(spacing: 10) {
            Toggle(
                "Move \(path) to the Trash",
                isOn: Binding(
                    get: { files.isTicked(copy) },
                    set: { files.setTicked(copy, in: group, $0) }
                )
            )
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(blocked != nil)
            .help(blocked ?? "Tick to move this copy to the Trash")
            .accessibilityLabel("Move \(path) to the Trash")
            .accessibilityHint(blocked ?? "Nothing is moved before you confirm.")
            Text(path)
                .font(.callout.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path)
                .layoutPriority(1)
            Spacer(minLength: 8)
            ViewOnlyMarker(state: files.trashability(for: copy.id))
            Text(copy.modified.formatted(date: .abbreviated, time: .omitted))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 96, alignment: .trailing)
                .help("Last modified \(copy.modified.formatted(date: .abbreviated, time: .shortened))")
                .accessibilityLabel("Modified \(copy.modified.formatted(date: .abbreviated, time: .omitted))")
            ByteText(bytes: copy.allocatedBytes)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(minWidth: 68, alignment: .trailing)
                .help("Size on disk")
            Button("Reveal in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([copy.url])
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(revealReason != nil)
            .help(revealReason ?? "Show this copy in Finder")
            .accessibilityLabel("Reveal \(copy.url.lastPathComponent) in Finder")
        }
        .padding(.vertical, 7)
    }
}

/// Files the search left out, closed until asked for.
private struct SkippedFilesNote: View {
    let skipped: [DuplicateSkippedFile]
    let home: URL
    @State private var isOpen = false

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(skipped, id: \.url) { file in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(CleanUpText.displayPath(file.url, home: home))
                            .font(.callout.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(FilesText.skipReason(file.reason))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 6)
        } label: {
            Text("\(CleanUpText.count(skipped.count, "file")) not compared")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .accessibilityHint("Lists the files the search left out, each with its reason")
    }
}
