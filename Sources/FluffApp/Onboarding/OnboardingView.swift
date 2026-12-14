import AppKit
import FluffKit
import SwiftUI

/// The onboarding sheet: what the app does, Full Disk Access, first scan.
/// Every step can be skipped and the app works the same afterwards.
struct OnboardingView: View {
    @Environment(OnboardingModel.self) private var onboarding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Step \(onboarding.step.rawValue + 1) of \(OnboardingStep.allCases.count)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(onboarding.step.title)
                .font(.title2.bold())
                .padding(.bottom, 16)
                .accessibilityAddTraits(.isHeader)

            Group {
                switch onboarding.step {
                case .promise: PromiseStep()
                case .fullDiskAccess: FullDiskAccessStep()
                case .firstScan: FirstScanStep()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()
                .padding(.vertical, 12)
            footer
        }
        .padding(Layout.contentPadding)
        // Fits the smallest main window with room to spare, see `Layout.minWindowHeight`.
        .frame(width: 540, height: 452)
    }

    private var footer: some View {
        HStack {
            if !onboarding.step.isLast {
                Button("Skip") { onboarding.isPresented = false }
                    .keyboardShortcut(.cancelAction)
                    .help("Close onboarding. You can open it again from Settings.")
            }
            Spacer()
            if !onboarding.step.isFirst {
                Button("Back") { onboarding.goBack() }
            }
            Button(onboarding.step.isLast ? "Done" : "Continue") { onboarding.goForward() }
                .keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Step 1

private struct PromiseStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Fluff shows how healthy your disk is, what uses the space, and what can safely go.")
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                Text("It does")
                    .font(.headline)
                PromiseRow(systemImage: "checkmark.circle", text: "Explain every suggestion: why it is there and how it comes back.")
                PromiseRow(systemImage: "checkmark.circle", text: "List the exact paths and commands before anything runs.")
                PromiseRow(systemImage: "checkmark.circle", text: "Keep working without Full Disk Access and tell you what it skipped.")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("It does not")
                    .font(.headline)
                PromiseRow(systemImage: "xmark.circle", text: "Delete anything without your click on a list of exact items.")
                PromiseRow(systemImage: "xmark.circle", text: "Collect or send your data. It makes no network requests.")
                PromiseRow(systemImage: "xmark.circle", text: "Ask for an admin password or install a helper.")
            }
        }
    }
}

/// One line with a symbol in front. Every list in onboarding uses it, so the steps look alike.
private struct PromiseRow: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Step 2

private struct FullDiskAccessStep: View {
    @Environment(OnboardingModel.self) private var onboarding

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Full Disk Access lets Fluff measure folders macOS keeps closed, such as Mail and Messages. It is optional. Without it the app still works and skips those folders.")
                .fixedSize(horizontal: false, vertical: true)

            AccessStatusRow(status: onboarding.accessStatus)

            HStack {
                Button("Open System Settings") { onboarding.openFullDiskAccessSettings() }
                    .help("Opens Privacy & Security > Full Disk Access")
                Button("Check again") { Task { await onboarding.refreshAccess() } }
            }

            Text("In System Settings, turn on Fluff in the list. If it is missing, add it with the plus button. If the status here does not change, quit and reopen Fluff.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if onboarding.accessStatus != .granted {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Skipped without Full Disk Access")
                        .font(.headline)
                    ForEach(SkippedArea.protectedWithoutFullDiskAccess, id: \.self) { area in
                        PromiseRow(systemImage: "minus.circle", text: area)
                    }
                }
            }
        }
        // Live status: check now, every two seconds while this step shows, and whenever the
        // app becomes active again, for example after returning from System Settings.
        .task {
            while !Task.isCancelled {
                await onboarding.refreshAccess()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await onboarding.refreshAccess() }
        }
    }
}

private struct AccessStatusRow: View {
    let status: FullDiskAccessStatus?

    var body: some View {
        HStack(spacing: 8) {
            if status == nil {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .imageScale(.large)
            }
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Full Disk Access status: \(text)")
    }

    private var symbol: String {
        switch status {
        case .granted: "checkmark.circle.fill"
        case .notGranted: "exclamationmark.circle.fill"
        case .unknown, nil: "questionmark.circle.fill"
        }
    }

    private var color: Color {
        switch status {
        case .granted: .green
        case .notGranted: .orange
        case .unknown, nil: .secondary
        }
    }

    private var text: String {
        switch status {
        case .granted: "Full Disk Access is on."
        case .notGranted: "Full Disk Access is off."
        case .unknown: "Could not tell whether Full Disk Access is on."
        case nil: "Checking"
        }
    }
}

// MARK: - Step 3

private struct FirstScanStep: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.canScan {
                Text("The first scan measures your home folder. It only reads. Nothing is removed.")
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("What the scan does")
                        .font(.headline)
                    PromiseRow(systemImage: "checkmark.circle", text: "Reads names and sizes. File contents are never opened.")
                    PromiseRow(systemImage: "checkmark.circle", text: "Leaves files that live only in the cloud alone, so nothing is downloaded.")
                    PromiseRow(systemImage: "checkmark.circle", text: "Fills Overview, Clean up and Explore when it is done.")
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("First scan")
                        .font(.headline)
                    scanState
                }
            } else {
                Label("Not available in this build yet", systemImage: "clock")
                    .font(.headline)
                Text("This build of Fluff cannot scan yet. When it can, the Scan button in the toolbar starts the first scan. Until then the screens stay empty and say why.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var scanState: some View {
        switch model.scanState {
        case .unavailable:
            EmptyView()
        case .idle:
            Button("Start scan", systemImage: "arrow.clockwise") { model.startScan() }
                .buttonStyle(.borderedProminent)
            Text("You can also skip this and use the Scan button in the toolbar later.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .scanning(let progress):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                if let progress {
                    Text("Scanning. \(progress.entriesSeen.formatted()) items, \(ByteFormat.string(progress.bytesSeen)) so far.")
                        .monospacedDigit()
                } else {
                    Text("Scanning")
                }
            }
            .accessibilityElement(children: .combine)
            Button("Stop") { model.cancelScan() }
        case .finished:
            Label("Scan finished. Close this window to see the results.", systemImage: "checkmark.circle.fill")
            skippedAreas
        case .failed(let message):
            Label("The scan failed. \(message)", systemImage: "exclamationmark.triangle")
            Button("Try again") { model.startScan() }
        }
    }

    @ViewBuilder
    private var skippedAreas: some View {
        let areas = SkippedArea.summarize(model.skipped, home: model.scanRoot)
        if areas.isEmpty {
            Text("No folders were skipped for lack of permission.")
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Skipped for lack of permission")
                    .font(.subheadline.weight(.semibold))
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(areas) { area in
                            Text("\(area.displayPath) (\(area.count))")
                                .monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 64)
            }
            .font(.callout)
        }
    }
}

#Preview {
    OnboardingView()
        .environment(AppModel.preview())
        .environment(OnboardingModel())
}
