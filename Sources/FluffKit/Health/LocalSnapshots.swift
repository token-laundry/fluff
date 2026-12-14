import Foundation

/// Local Time Machine snapshots as listed by `tmutil listlocalsnapshots`. Informational only.
public enum LocalSnapshots {
    public static let tmutil = URL(fileURLWithPath: "/usr/bin/tmutil")

    /// Snapshot names from the command output. Skips the `Snapshots for disk` header and blank lines.
    public static func parse(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Snapshots for disk") }
    }

    /// Lists local snapshots for `volume`. Returns an empty list when tmutil fails.
    public static func list(
        volume: String = "/",
        runner: any CommandRunning,
        executable: URL = LocalSnapshots.tmutil
    ) async -> [String] {
        guard let output = try? await runner.runInBackground(Command(.path(executable.path), arguments: ["listlocalsnapshots", volume])),
            output.exitCode == 0
        else { return [] }
        return parse(output.stdout)
    }
}
