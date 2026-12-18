import AppKit
import FluffKit
import SwiftUI

/// Shows the prompt Fluff prepared about one finding and copies it. Fluff sends nothing:
/// the person pastes the text into the assistant they use.
struct AssistantPromptSheet: View {
    /// What the prompt is about: the name of a finding, or of a file or folder.
    let subject: String
    let prompt: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ask an AI assistant about \(subject)")
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Text("Fluff sends nothing. Copy the text and paste it into the assistant you use, best the one that owns this data. It asks for advice only, and removing stays with you.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Divider()
            ScrollView {
                Text(prompt)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .accessibilityLabel("Prepared prompt")
            Divider()
            HStack {
                if copied {
                    Label("Copied", systemImage: "checkmark")
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Spacer(minLength: 0)
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Copy Prompt") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(prompt, forType: .string)
                    copied = true
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 620, height: 520)
    }
}
