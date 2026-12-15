import AppKit
import FluffKit
import QuickLook
import SwiftUI

/// Large and old files of the last scan: filters and sort on top, the list, and the actions
/// for the selection below. Arrow keys move, Shift and Command extend the selection, Space
/// shows Quick Look.
struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    @Bindable var files: FilesViewModel
    @State private var previewURL: URL?

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()
            list
            Divider()
            actionBar
        }
        .quickLookPreview($previewURL)
    }

    // MARK: Filters

    private var filterBar: some View {
        HStack(spacing: 12) {
            Picker("Kind", selection: $files.kindFilter) {
                Text("All kinds").tag(FileContentKind?.none)
                ForEach(files.availableKinds, id: \.self) { kind in
                    Label(kind.title, systemImage: kind.systemImage).tag(FileContentKind?.some(kind))
                }
            }
            .help("Show one kind of file only. The kind is told from the file extension.")
            .accessibilityLabel("Kind")
            Picker("Age", selection: $files.ageFilter) {
                ForEach(FilesAgeFilter.allCases) { Text($0.title).tag($0) }
            }
            .help("Show only files that were not modified for this long")
            .accessibilityLabel("Age")
            Picker("Size", selection: $files.sizeFilter) {
                ForEach(FilesSizeFilter.allCases) { Text($0.title).tag($0) }
            }
            .help("Show only files of at least this size on disk")
            .accessibilityLabel("Minimum size")
            Spacer(minLength: 8)
            Picker("Sort by", selection: $files.sort) {
                Text("Size").tag(LargeFileSort.size)
                Text("Age").tag(LargeFileSort.age)
                Text("Name").tag(LargeFileSort.name)
            }
            .help("Largest first, longest untouched first, or by name")
            .accessibilityLabel("Sort by")
        }
        .pickerStyle(.menu)
        .fixedSize(horizontal: false, vertical: true)
        .barColumn(vertical: 8)
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        let visible = files.visibleLargeFiles
        if visible.isEmpty {
            ContentUnavailableView {
                Label(
                    files.largeFiles.isEmpty ? "No large files" : "No file matches",
                    systemImage: files.largeFiles.isEmpty ? "doc" : "line.3.horizontal.decrease.circle")
            } description: {
                Text(
                    files.largeFiles.isEmpty
                        ? "The last scan lists no file of \(ByteFormat.string(LargeFiles.minimumBytes)) or more outside the cleanup rules, the Library, hidden folders and packages."
                        : "The last scan has \(CleanUpText.count(files.largeFiles.count, "large file")), but none passes these filters.")
            } actions: {
                if !files.largeFiles.isEmpty {
                    Button("Clear Filters") {
                        files.kindFilter = nil
                        files.ageFilter = .any
                        files.sizeFilter = .base
                    }
                }
            }
        } else {
            List(selection: $files.largeSelection) {
                ForEach(visible) { file in
                    LargeFileRow(file: file, home: files.home, state: files.trashability(for: file.id))
                        .tag(file.id)
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if !ids.isEmpty {
                    Button("Quick Look") { select(ids); quickLook() }
                    Button("Reveal in Finder") { select(ids); reveal() }
                    Button("Show in Explore") { select(ids); showInExplore() }
                    Divider()
                    Button("Move to Trash") { select(ids); files.reviewLargeTrash() }
                }
            } primaryAction: { ids in
                select(ids)
                quickLook()
            }
            .onKeyPress(.space) {
                quickLook()
                return .handled
            }
            .accessibilityLabel("Large files, \(visible.count) listed")
        }
    }

    private func select(_ ids: Set<String>) {
        files.largeSelection = ids
    }

    // MARK: Actions

    private var single: LargeFile? {
        let selected = files.selectedLargeFiles
        return selected.count == 1 ? selected[0] : nil
    }

    /// Why Quick Look and Show in Explore, which take one file, cannot act.
    private var singleUnavailableReason: String? {
        guard let file = single else {
            return files.selectedLargeFiles.isEmpty ? "Select a file first." : "Select one file."
        }
        return filesUnavailableReason(file.url, files: files)
    }

    private var revealUnavailableReason: String? {
        let selected = files.selectedLargeFiles
        guard let first = selected.first else { return "Select a file first." }
        return filesUnavailableReason(first.url, files: files)
    }

    private var exploreUnavailableReason: String? {
        guard single != nil else {
            return files.selectedLargeFiles.isEmpty ? "Select a file first." : "Select one file."
        }
        return model.tree == nil ? "Nothing scanned yet." : nil
    }

    private func quickLook() {
        guard singleUnavailableReason == nil, let file = single else { return }
        previewURL = file.url
    }

    private func reveal() {
        guard revealUnavailableReason == nil else { return }
        NSWorkspace.shared.activateFileViewerSelecting(files.selectedLargeFiles.map(\.url))
    }

    private func showInExplore() {
        guard exploreUnavailableReason == nil, let file = single else { return }
        model.showInExplore(file)
    }

    private var actionBar: some View {
        ViewThatFits(in: .horizontal) {
            bar(iconOnly: false)
            bar(iconOnly: true)
        }
        .barColumn(vertical: 8)
        .frame(minHeight: 52)
        .background(.bar)
    }

    private func bar(iconOnly: Bool) -> some View {
        let trashReason = files.largeTrashUnavailableReason
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary)
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: iconOnly ? .infinity : nil, alignment: .leading)
            .accessibilityElement(children: .combine)
            if !iconOnly { Spacer(minLength: 12) }
            HStack(spacing: 8) {
                Button("Quick Look", systemImage: "eye", action: quickLook)
                    .keyboardShortcut("y", modifiers: .command)
                    .disabled(singleUnavailableReason != nil)
                    .help(singleUnavailableReason ?? "Preview the selected file (Space or Command-Y)")
                Button("Reveal in Finder", systemImage: "folder", action: reveal)
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(revealUnavailableReason != nil)
                    .help(revealUnavailableReason ?? "Show the selected files in Finder (Shift-Command-R)")
                Button("Show in Explore", systemImage: SidebarItem.explore.systemImage, action: showInExplore)
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(exploreUnavailableReason != nil)
                    .help(exploreUnavailableReason ?? "Select this file in Explore, in its folder (Command-E)")
                Button("Move to Trash", systemImage: "trash") { files.reviewLargeTrash() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(trashReason != nil)
                    .help(trashReason ?? "Asks first, then moves the selected files to the Trash (Command-Delete). View only files are left out. Put them back from History.")
                    .accessibilityHint(trashReason ?? "Opens the confirmation sheet. Nothing is moved before you confirm.")
            }
            .labelStyle(iconOnly ? AnyFilesLabelStyle(.iconOnly) : AnyFilesLabelStyle(.titleAndIcon))
            .fixedSize()
        }
    }

    private var summary: String {
        let selected = files.selectedLargeFiles
        if selected.isEmpty {
            let visible = files.visibleLargeFiles
            return "\(CleanUpText.count(visible.count, "file")), \(ByteFormat.string(files.visibleLargeBytes))"
        }
        let bytes = selected.reduce(0) { $0 + $1.bytes }
        return "\(CleanUpText.count(selected.count, "file")) selected, \(ByteFormat.string(bytes))"
    }

    private var detail: String {
        let selected = files.selectedLargeFiles
        if selected.isEmpty { return "Select files to see what you can do with them." }
        if selected.count == 1 {
            return files.unavailableReason(for: selected[0].id) ?? CleanUpText.displayPath(selected[0].url, home: files.home)
        }
        let viewOnly = selected.count - files.largeTrashCandidates.count
        return viewOnly == 0
            ? "All of them can be moved to the Trash."
            : "\(viewOnly) of them cannot be moved to the Trash from here and would be left out."
    }
}

private struct LargeFileRow: View {
    let file: LargeFile
    let home: URL
    let state: FileTrashability

    private var folder: String {
        CleanUpText.displayPath(file.url.deletingLastPathComponent(), home: home)
    }

    private var age: String {
        FilesText.age(days: file.ageDays).map { $0 == "today" ? "modified today" : "untouched \($0)" } ?? "no date"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: file.kind.systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(file.url.lastPathComponent)
                Text(folder)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folder)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            ViewOnlyMarker(state: state)
            Text(age)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 130, alignment: .trailing)
                .help(file.modified.map { "Last modified \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "The scan has no date for this file")
            ByteText(bytes: file.bytes)
                .lineLimit(1)
                .frame(minWidth: 72, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        var parts = [file.url.lastPathComponent, file.kind.title, ByteFormat.string(file.bytes), age, "in \(folder)"]
        switch state {
        case .allowed: break
        case .checking: parts.append(FilesText.checking)
        case .viewOnly(let reason): parts.append(FilesText.viewOnly(reason))
        }
        return parts.joined(separator: ", ")
    }
}

/// Lets a bar switch between full labels and icons.
struct AnyFilesLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView

    init(_ style: some LabelStyle) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}
