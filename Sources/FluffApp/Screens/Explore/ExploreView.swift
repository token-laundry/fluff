import AppKit
import FluffKit
import QuickLook
import SwiftUI

/// Treemap and outline over one scan result, with the breadcrumb on top and the actions for
/// the selection below.
struct ExploreView: View {
    let tree: SizeTree
    let findings: [Finding]
    /// True when the tree is sample data with no files behind it.
    let isFakeData: Bool
    /// Breadcrumb name for the scan root.
    let rootTitle: String
    /// Plans and confirms "Move to Trash". The same view model, sheet and executor as Clean up.
    let cleanUp: CleanUpViewModel

    @State private var navigator: ExploreNavigator
    @Environment(\.exploreReveal) private var revealRequest
    @State private var previewURL: URL?
    /// The item whose prompt for an AI assistant is on screen.
    @State private var assistantNode: SizeNode?

    /// The outline takes this share of the width, within its limits: enough for names at the
    /// smallest window, and no wider than a list reads well in a very wide one.
    static let outlineShare: CGFloat = 0.3
    static let outlineMinWidth: CGFloat = 280
    static let outlineMaxWidth: CGFloat = 460

    init(tree: SizeTree, findings: [Finding], isFakeData: Bool, rootTitle: String, cleanUp: CleanUpViewModel) {
        self.tree = tree
        self.findings = findings
        self.isFakeData = isFakeData
        self.rootTitle = rootTitle
        self.cleanUp = cleanUp
        _navigator = State(initialValue: ExploreNavigator(root: tree.root))
    }

    var body: some View {
        content
            // Another screen asked for an item: select it, which opens the outline down to it.
            .sheet(isPresented: Binding(get: { assistantNode != nil }, set: { if !$0 { assistantNode = nil } })) {
                if let node = assistantNode {
                    AssistantPromptSheet(subject: node.url.lastPathComponent, prompt: assistantPrompt(for: node))
                }
            }
            .task(id: revealRequest.id) {
                guard let id = revealRequest.id else { return }
                navigator.selectedID = id
                revealRequest.done()
            }
    }

    private var content: some View {
        VStack(spacing: 0) {
            ExploreBreadcrumb(navigator: navigator, rootTitle: rootTitle)
            Divider()
            GeometryReader { proxy in
                let outlineWidth = min(
                    max(proxy.size.width * Self.outlineShare, Self.outlineMinWidth), Self.outlineMaxWidth)
                HStack(spacing: 0) {
                    ExploreTreemap(navigator: navigator, onPrimaryAction: open)
                        .padding(.leading, Layout.contentPadding)
                        .padding(.trailing, 12)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    ExploreOutline(
                        navigator: navigator, isCompact: outlineWidth < 340, onPrimaryAction: open, onQuickLook: quickLook
                    )
                    .frame(width: outlineWidth)
                    .frame(maxHeight: .infinity)
                }
            }
            Divider()
            ExploreActionBar(
                navigator: navigator,
                fileUnavailableReason: fileUnavailableReason,
                trashUnavailableReason: trashUnavailableReason,
                quickLook: quickLook,
                reveal: reveal,
                moveToTrash: moveToTrash,
                askAssistant: { assistantNode = navigator.selectedNode }
            )
        }
        .quickLookPreview($previewURL)
        .onChange(of: findings, initial: true) { _, newValue in
            navigator.update(findings: newValue)
        }
    }

    // MARK: Actions

    private func open(_ node: SizeNode) {
        if navigator.canOpen(node) {
            navigator.open(node)
        } else if fileUnavailableReason(node) == nil {
            previewURL = node.url
        }
    }

    private func quickLook() {
        guard let node = navigator.selectedNode, fileUnavailableReason(node) == nil else { return }
        previewURL = node.url
    }

    private func reveal() {
        guard let node = navigator.selectedNode, fileUnavailableReason(node) == nil else { return }
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    /// Opens the confirmation sheet for the selected item. Nothing is moved here: the sheet's
    /// button hands the one action plan to the executor, behind the guard.
    private func moveToTrash() {
        guard let node = navigator.selectedNode, trashUnavailableReason(node) == nil else { return }
        cleanUp.reviewManualTrash(Self.item(for: node))
    }

    /// The prompt about `node` for an AI assistant: its size, what it holds and its rule.
    private func assistantPrompt(for node: SizeNode) -> String {
        AssistantPrompt.text(
            forPath: node.url, bytes: node.bytes, isDirectory: node.isDirectory,
            entries: node.children.map { (name: $0.url.lastPathComponent, bytes: $0.bytes) },
            matchedRule: navigator.finding(for: node)?.rule.name, home: cleanUp.home)
    }

    private static func item(for node: SizeNode) -> Item {
        Item(url: node.url, bytes: node.bytes, inode: node.inode, modified: node.modified)
    }

    /// Why "Move to Trash" cannot act on `node`, or nil when it can.
    private func trashUnavailableReason(_ node: SizeNode) -> String? {
        if let reason = fileUnavailableReason(node) { return reason }
        if !cleanUp.canClean { return "Not available yet." }
        if cleanUp.phase != .choosing { return "Another cleanup is open. Finish or close it first." }
        if cleanUp.scanIsTooOld { return "This scan is more than a day old. Scan again first." }
        if let reason = ManualTrash.protectedReason(for: node.url, home: cleanUp.home) { return reason }
        if !cleanUp.canReviewManualTrash(Self.item(for: node)) {
            return "Only items inside your home folder can be moved to the Trash from here."
        }
        return nil
    }

    /// Why Quick Look and Reveal cannot act on `node`, or nil when they can.
    private func fileUnavailableReason(_ node: SizeNode) -> String? {
        if isFakeData { return "Sample data has no files on disk." }
        if !FileManager.default.fileExists(atPath: node.url.path) { return "This item is no longer on disk." }
        return nil
    }
}

/// Path from the scan root to the current folder. Each part goes back to that folder.
private struct ExploreBreadcrumb: View {
    let navigator: ExploreNavigator
    let rootTitle: String

    var body: some View {
        HStack(spacing: 8) {
            Button { navigator.goUp() } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(UpButtonStyle())
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(!navigator.canGoUp)
            .help(navigator.canGoUp ? "Go to the enclosing folder (Command-Up Arrow)" : "This is the top folder of the scan")
            .accessibilityLabel("Enclosing Folder")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(navigator.path.enumerated()), id: \.element.id) { level, node in
                        if level > 0 {
                            Image(systemName: "chevron.compact.right")
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        let name = level == 0 ? rootTitle : node.url.lastPathComponent
                        if level == navigator.path.count - 1 {
                            Text(name).fontWeight(.semibold)
                                .lineLimit(1)
                                .padding(.horizontal, 4)
                                .accessibilityLabel("Current folder: \(name)")
                        } else {
                            Button(name) { navigator.goBack(toLevel: level) }
                                .buttonStyle(.link)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.horizontal, 4)
                                .accessibilityHint("Goes back to this folder")
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Path")

            Spacer(minLength: 8)
            ByteText(bytes: navigator.current.bytes)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel("Folder size \(ByteFormat.string(navigator.current.bytes))")
            ExploreLegend()
        }
        .padding(.horizontal, Layout.contentPadding)
        .padding(.vertical, 8)
    }
}

/// The Up button. Drawn by hand so the disabled state stays readable in dark mode, where the
/// system's disabled bordered button all but disappears.
private struct UpButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .opacity(isEnabled ? 1 : 0.7)
            .frame(width: 30, height: 22)
            .background(
                Color.primary.opacity(configuration.isPressed ? 0.2 : (isEnabled ? 0.1 : 0.05)),
                in: RoundedRectangle(cornerRadius: 5)
            )
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(isEnabled ? 0.12 : 0.1)))
            .contentShape(Rectangle())
    }
}

/// What the treemap colors mean. Each entry stays on one line. When the full wording does not
/// fit, a shorter one is used.
private struct ExploreLegend: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            entries(suffix: " match", note: "Other colors match the list")
            entries(suffix: "", note: nil)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Colors: green is a Safe rule match, orange a Review rule match, every other color ties a tile to its row in the list")
        .help("Green is a Safe rule match, orange a Review rule match. Every other color ties a tile to its row in the list.")
    }

    private func entries(suffix: String, note: String?) -> some View {
        HStack(spacing: 10) {
            ForEach([Tier.safe, Tier.review], id: \.self) { tier in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(tier.color.opacity(0.6)).frame(width: 10, height: 10)
                    Text(tier.title + suffix)
                }
            }
            if let note { Text(note) }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// The selection and what can be done with it.
private struct ExploreActionBar: View {
    let navigator: ExploreNavigator
    let fileUnavailableReason: (SizeNode) -> String?
    let trashUnavailableReason: (SizeNode) -> String?
    let quickLook: () -> Void
    let reveal: () -> Void
    let moveToTrash: () -> Void
    let askAssistant: () -> Void

    var body: some View {
        // Full button labels when the name and its details fit next to them, icons otherwise.
        ViewThatFits(in: .horizontal) {
            bar(iconOnly: false, fitted: true)
            bar(iconOnly: true, fitted: false)
        }
        .padding(.horizontal, Layout.contentPadding)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
    }

    private func bar(iconOnly: Bool, fitted: Bool) -> some View {
        HStack(spacing: 12) {
            Group {
                if let node = navigator.selectedNode {
                    details(for: node, fitted: fitted)
                } else {
                    Text("Select an item to see its size and what you can do with it.")
                        .foregroundStyle(.secondary)
                        .lineLimit(fitted ? 1 : 2)
                        .fixedSize(horizontal: fitted, vertical: true)
                }
            }
            .frame(maxWidth: fitted ? nil : .infinity, alignment: .leading)
            if fitted { Spacer(minLength: 12) }
            buttons(for: navigator.selectedNode, iconOnly: iconOnly)
                .fixedSize()
        }
    }

    /// `fitted` asks for the full width of the text, so `ViewThatFits` can tell whether it fits.
    private func details(for node: SizeNode, fitted: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: node.isDirectory ? "folder" : "doc")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        .help(node.url.lastPathComponent)
                    if let finding = navigator.finding(for: node) {
                        TierBadge(tier: finding.rule.tier)
                    }
                }
                Text(summary(for: node))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(fitted ? 1 : 2)
                    .truncationMode(.tail)
                    .help(summary(for: node))
            }
            .fixedSize(horizontal: fitted, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func summary(for node: SizeNode) -> String {
        var parts = [ByteFormat.string(node.bytes)]
        let total = navigator.current.bytes
        if total > 0 {
            // Same number style as ByteFormat, whatever the locale.
            let percent = Double(node.bytes) / Double(total) * 100
            if percent >= 10 {
                parts.append("\(Int(percent.rounded()))% of this folder")
            } else if percent >= 0.1 {
                parts.append(String(format: "%.1f%% of this folder", percent))
            } else {
                parts.append("under 0.1% of this folder")
            }
        }
        if let modified = node.modified {
            parts.append("modified \(modified.formatted(.relative(presentation: .named)))")
        }
        if let finding = navigator.finding(for: node) {
            parts.append("matches \(finding.rule.name)")
        }
        return parts.joined(separator: ", ")
    }

    private func buttons(for node: SizeNode?, iconOnly: Bool) -> some View {
        let reason = node.flatMap(fileUnavailableReason)
        let enabled = node != nil && reason == nil
        let trashReason = node.flatMap(trashUnavailableReason)
        let trashEnabled = node != nil && trashReason == nil

        return HStack(spacing: 8) {
            Button("Quick Look", systemImage: "eye", action: quickLook)
                .keyboardShortcut("y", modifiers: .command)
                .disabled(!enabled)
                .help(reason ?? "Preview the selected item (Space or Command-Y)")
            Button("Reveal in Finder", systemImage: "folder", action: reveal)
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!enabled)
                .help(reason ?? "Show the selected item in Finder (Shift-Command-R)")
            Button("Ask AI", systemImage: "sparkles", action: askAssistant)
                .disabled(node == nil)
                .help("Prepares a question about the selected item for an AI assistant. Fluff sends nothing.")
                .accessibilityLabel("Ask an AI assistant")
            Button("Move to Trash", systemImage: "trash", action: moveToTrash)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!trashEnabled)
                .help(trashReason ?? "Asks first, then moves the selected item to the Trash (Command-Delete). Put it back from History.")
                .accessibilityHint(trashReason ?? "Opens the confirmation sheet. Nothing is moved before you confirm.")
        }
        .labelStyle(iconOnly ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
    }
}

/// Lets the action bar switch between full labels and icons.
private struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView

    init(_ style: some LabelStyle) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}
