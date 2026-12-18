import FluffKit
import SwiftUI

/// Two lists over the user's own files: large and old files, and exact duplicates. Layout in
/// section 10 of docs/design.md.
///
/// All state and every decision live in `FilesViewModel`. Nothing here can remove anything:
/// "Move to Trash" opens the confirmation sheet `MainWindow` presents, the same one Clean up
/// and Explore use.
struct FilesScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let files = model.files
        if files.hasScan {
            content(files)
        } else {
            ContentUnavailableView {
                Label(SidebarItem.files.title, systemImage: SidebarItem.files.systemImage)
            } description: {
                Text(scanUnavailableReason(model) ?? "Nothing scanned yet. Click Scan to start.")
            } actions: {
                if model.canScan, !model.isScanning {
                    Button("Scan") { model.startScan() }
                        .help("Scan the home folder. Both lists are read from the scan.")
                }
            }
        }
    }

    private func content(_ files: FilesViewModel) -> some View {
        @Bindable var files = files
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("List", selection: $files.tab) {
                    ForEach(FilesTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 0)
                Text(model.isScanning ? "Scanning. The lists are from the last scan." : "Your own files. Nothing here is recommended or selected for you.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .barColumn()
            Divider()
            // Fills what is left, so a short page such as the start of Duplicates does not
            // pull the bar to the middle of the window.
            Group {
                switch files.tab {
                case .largeAndOld: LargeFilesView(files: files)
                case .duplicates: DuplicatesView(files: files)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension FileContentKind {
    var title: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .image: "Image"
        case .archive: "Archive"
        case .diskImage: "Disk image"
        case .document: "Document"
        case .other: "Other"
        }
    }

    var systemImage: String {
        switch self {
        case .video: "film"
        case .audio: "waveform"
        case .image: "photo"
        case .archive: "archivebox"
        case .diskImage: "opticaldiscdrive"
        case .document: "doc.text"
        case .other: "doc"
        }
    }
}

/// The lock on a file the guard would refuse, or the wait while it is asked. Nothing for a
/// file that may go to the Trash.
struct ViewOnlyMarker: View {
    let state: FileTrashability

    var body: some View {
        switch state {
        case .allowed:
            EmptyView()
        case .checking:
            Image(systemName: "hourglass")
                .foregroundStyle(.tertiary)
                .help(FilesText.checking)
                .accessibilityLabel(FilesText.checking)
        case .viewOnly(let reason):
            Label("View only", systemImage: "lock.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
                .fixedSize()
                .help(FilesText.viewOnly(reason))
                .accessibilityLabel(FilesText.viewOnly(reason))
        }
    }
}

/// Why Quick Look and Reveal cannot act on a file, or nil when they can.
@MainActor
func filesUnavailableReason(_ url: URL, files: FilesViewModel) -> String? {
    if !files.removalEnabled { return FilesText.sampleData }
    if !FileManager.default.fileExists(atPath: url.path) { return "This file is no longer on disk." }
    return nil
}

#Preview {
    FilesScreen()
        .environment(AppModel.preview())
        .frame(width: 900, height: 560)
}
