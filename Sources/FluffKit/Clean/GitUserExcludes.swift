import Foundation

/// The user's own ignore file for git, such as the one that lists `.DS_Store`.
///
/// Git runs without the user's configuration here (`GitLsFilesCheck.environment`), so
/// without this file a globally ignored file counts as untracked: `git worktree remove`
/// then refuses a worktree that is clean in the terminal. Only the path of this one file is
/// taken from the configuration, read as text. Git is not asked, and no other setting of
/// the user reaches a git call.
public enum GitUserExcludes {
    /// The file `core.excludesFile` names in `~/.gitconfig` or `~/.config/git/config`, else
    /// `~/.config/git/ignore`, which git reads when nothing is set. Nil when that file does
    /// not exist or is not an absolute path to a regular file. Includes are not followed.
    public static func file(home: String) -> String? {
        let fileManager = FileManager.default
        let configs = ["\(home)/.gitconfig", "\(home)/.config/git/config"]
        let configured = configs.lazy
            .compactMap { fileManager.contents(atPath: $0) }
            .compactMap { excludesFile(inConfig: String(decoding: $0, as: UTF8.self), home: home) }
            .first
        let path = configured ?? "\(home)/.config/git/ignore"
        var isDirectory: ObjCBool = false
        guard path.hasPrefix("/"), fileManager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }
        return path
    }

    /// In front of a git call that has to see the ignore file, after `GitWorktreeCommands.prefix`.
    public static func arguments(home: String) -> [String] {
        file(home: home).map { ["-c", "core.excludesFile=\($0)"] } ?? []
    }

    /// The value of `excludesfile` in the `[core]` section of a git config text, with a
    /// leading `~/` replaced by `home`. The last one wins, as in git.
    static func excludesFile(inConfig text: String, home: String) -> String? {
        var inCore = false
        var found: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inCore = line.lowercased().replacingOccurrences(of: " ", with: "").hasPrefix("[core]")
                continue
            }
            guard inCore, let equals = line.firstIndex(of: "=") else { continue }
            guard line[..<equals].trimmingCharacters(in: .whitespaces).lowercased() == "excludesfile" else { continue }
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            } else if let comment = value.firstIndex(where: { $0 == "#" || $0 == ";" }) {
                value = value[..<comment].trimmingCharacters(in: .whitespaces)
            }
            if value.hasPrefix("~/") { value = home + value.dropFirst(1) }
            found = value.isEmpty ? nil : value
        }
        return found
    }
}
