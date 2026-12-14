import Foundation

/// The app was called Lint Trap before it was called Fluff, and kept its files in folders
/// of that name. On start the old folders are renamed to the new ones, so history, settings,
/// the ignore list and the action log carry over.
///
/// A folder is only ever renamed, never merged and never removed: when the new folder is
/// already there, the old one stays where it is.
public enum LegacyData {
    /// Old folder and new folder, both relative to the home folder.
    public static let moves: [(from: String, to: String)] = [
        ("Library/Application Support/LintTrap", "Library/Application Support/Fluff"),
        ("Library/Logs/LintTrap", "Library/Logs/Fluff"),
    ]

    /// The old folders, for the guard: until they are carried over they hold the same
    /// records as the new ones and get the same protection.
    public static let folders: [String] = moves.map(\.from)

    /// Renames each old folder that has no new counterpart. Returns the new folders that
    /// were created this way. A rename that fails leaves the old folder in place.
    @discardableResult
    public static func carryOver(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [URL] {
        var carried: [URL] = []
        for move in moves {
            let old = home.appendingPathComponent(move.from, isDirectory: true)
            let new = home.appendingPathComponent(move.to, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: old.path, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  !fileManager.fileExists(atPath: new.path)
            else { continue }
            do {
                try fileManager.moveItem(at: old, to: new)
                carried.append(new)
            } catch {
                continue
            }
        }
        return carried
    }
}
