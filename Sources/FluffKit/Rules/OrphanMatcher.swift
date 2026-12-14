import AppKit
import Foundation

/// Why the orphan matcher left a name in `~/Library` alone.
public enum OrphanSkipReason: String, Sendable, Equatable, CaseIterable {
    /// The name is not a bundle id, so nothing says which app it belongs to.
    case notABundleID
    /// Data of Apple or of a part of macOS.
    case apple
    /// An installed app, helper or extension may own it.
    case installed
    /// A group container whose team or group belongs to an installed app.
    case installedTeam
    /// An installed Homebrew formula may own it.
    case homebrew
    /// A running process may own it.
    case running
    /// It, or something inside it, changed within the last 30 days.
    case recentlyModified
    /// It is a symbolic link, cannot be read completely or holds nothing.
    case unreadable
    /// The user asked never to be shown it.
    case ignored
}

/// One name the orphan matcher looked at, and what it decided.
public struct OrphanCandidate: Sendable, Equatable {
    public let url: URL
    /// The bundle id read from the name, when there is one.
    public let bundleID: String?
    /// Nil when the entry is reported as an orphan.
    public let skipped: OrphanSkipReason?
    /// Size and identity, for entries that are reported.
    public let item: Item?
}

/// Finds data in `~/Library` that belongs to apps which are no longer installed.
///
/// Only reads names, sizes and dates. Nothing is removed or changed here.
/// Every doubt ends in a skip, and when the installed apps or the running processes
/// cannot be listed, nothing is reported at all.
public struct OrphanMatcher: Sendable {
    /// The folders of `~/Library` that are searched, from docs/design.md section 8.
    public static let libraryFolders = [
        "Application Support", "Caches", "Containers", "Group Containers", "Preferences",
        "Logs", "Saved Application State", "HTTPStorages", "WebKit",
    ]
    /// Bundle id prefixes of data that belongs to macOS itself, whatever is installed.
    public static let systemPrefixes = ["com.apple.", "org.cups."]
    /// Days without a change before data counts as left behind.
    public static let quietDays = 30

    public let home: URL
    public let ignore: IgnoreList
    public let sizer: any PathSizing
    public let runner: any CommandRunning
    public let sources: OrphanSources

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        ignore: IgnoreList = .empty,
        sizer: any PathSizing = FileSystemPathSizer(),
        runner: any CommandRunning = ProcessCommandRunner(),
        sources: OrphanSources? = nil
    ) {
        self.home = home
        self.ignore = ignore
        self.sizer = sizer
        self.runner = runner
        self.sources = sources ?? .system(home: home)
    }

    /// Issues of an `orphan` rule. Orphans can be wrong, so the rule must be Review tier and remove by Trash.
    public static func ruleIssues(_ rule: Rule) -> [RuleIssue] {
        guard rule.detect.kind == .orphan else { return [] }
        return rule.tier == .review && rule.remove.kind == .trash ? [] : [.orphanNeedsReviewAndTrash]
    }

    /// The finding for an `orphan` rule, never pre-selected. Nil when nothing is left behind,
    /// when the rule is not Review tier with Trash removal, or when the machine cannot be read with confidence.
    public func finding(for rule: Rule, tree: SizeTree) async -> Finding? {
        guard rule.detect.kind == .orphan, Self.ruleIssues(rule).isEmpty,
            let candidates = await candidates(tree: tree)
        else { return nil }
        let items = candidates.compactMap(\.item).sorted { $0.bytes > $1.bytes }
        let bytes = items.reduce(0) { $0 + $1.bytes }
        guard bytes > 0 else { return nil }
        if let minSize = rule.minSize.flatMap(ByteSize.parse), bytes < minSize { return nil }
        return Finding(
            rule: rule, items: items, bytes: bytes, lastUsed: items.compactMap(\.modified).max(), preselected: false)
    }

    /// Every name in the searched folders with the decision made for it, for a dry listing.
    /// Nil when the installed apps or the running processes cannot be listed.
    public func candidates(tree: SizeTree? = nil) async -> [OrphanCandidate]? {
        guard let installed = await sources.installedApps(runner), let running = try? sources.runningApps() else {
            return nil
        }
        let cutoff = sources.now().addingTimeInterval(-TimeInterval(Self.quietDays) * 86_400)
        var result: [OrphanCandidate] = []
        for folder in Self.libraryFolders {
            let directory = home.appendingPathComponent("Library").appendingPathComponent(folder)
            for name in await sizer.childNames(of: directory).sorted() {
                let url = directory.appendingPathComponent(name)
                result.append(await decide(url, folder: folder, installed: installed, running: running, cutoff: cutoff, tree: tree))
            }
        }
        return result
    }

    private func decide(
        _ url: URL, folder: String, installed: OrphanInstalledApps, running: [RunningApp], cutoff: Date, tree: SizeTree?
    ) async -> OrphanCandidate {
        let name = url.lastPathComponent
        func skip(_ reason: OrphanSkipReason, _ id: String? = nil) -> OrphanCandidate {
            OrphanCandidate(url: url, bundleID: id, skipped: reason, item: nil)
        }
        guard let owner = Self.owner(ofName: name, folder: folder) else { return skip(.notABundleID) }
        let id = owner.bundleID
        if Self.systemPrefixes.contains(where: id.lowercased().hasPrefix) { return skip(.apple, id) }
        if let team = owner.team, installed.teamIDs.contains(team.lowercased()) { return skip(.installedTeam, id) }
        if installed.appGroups.contains(name.lowercased()) { return skip(.installedTeam, id) }
        if installed.mayOwn(id) { return skip(.installed, id) }
        if installed.formulaOwns(id) { return skip(.homebrew, id) }
        let tokens = [name.lowercased(), id.lowercased()]
        if running.contains(where: { app in
            AppOwnership.owns(app, tokens: tokens)
                || app.bundleID.map { OrphanInstalledApps(bundleIDs: [$0]).mayOwn(id) } ?? false
        }) {
            return skip(.running, id)
        }
        if ignore.ignores(url, home: home) { return skip(.ignored, id) }

        guard let newest = Self.newestChange(in: url) else { return skip(.unreadable, id) }
        if newest >= cutoff { return skip(.recentlyModified, id) }
        let measured: Item?
        if let node = tree?.node(at: url) {
            measured = Item(url: node.url, bytes: node.bytes, inode: node.inode, modified: node.modified)
        } else {
            measured = await sizer.item(at: url)
        }
        guard let measured, measured.bytes > 0 else { return skip(.unreadable, id) }
        let item = Item(url: measured.url, bytes: measured.bytes, inode: measured.inode, modified: newest)
        return OrphanCandidate(url: url, bundleID: id, skipped: nil, item: item)
    }

    // MARK: names

    /// The bundle id a name in `folder` stands for, and the team id in front of it for group containers.
    /// Nil when the name does not clearly carry a bundle id.
    static func owner(ofName name: String, folder: String) -> (bundleID: String, team: String?)? {
        var text = Substring(name)
        var team: String?
        func strip(_ suffix: String, required: Bool) -> Bool {
            guard text.lowercased().hasSuffix(suffix.lowercased()) else { return !required }
            text = text.dropLast(suffix.count)
            return true
        }
        switch folder {
        case "Preferences":
            guard strip(".plist", required: true) else { return nil }
        case "Saved Application State":
            guard strip(".savedState", required: true) else { return nil }
        case "HTTPStorages":
            _ = strip(".binarycookies", required: false)
        case "Group Containers":
            if text.lowercased().hasPrefix("group.") {
                text = text.dropFirst("group.".count)
            } else {
                guard let dot = text.firstIndex(of: "."), isTeamID(text[..<dot]) else { return nil }
                team = String(text[..<dot])
                text = text[text.index(after: dot)...]
            }
        default:
            break
        }
        // App group names also show up outside Group Containers, for example as preference files.
        if folder != "Group Containers", text.lowercased().hasPrefix("group.") {
            text = text.dropFirst("group.".count)
        }
        guard isBundleID(text) else { return nil }
        return (String(text), team)
    }

    /// Ten uppercase letters and digits, the shape of an Apple developer team id.
    static func isTeamID(_ text: Substring) -> Bool {
        text.count == 10 && text.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    /// Reverse DNS with at least three parts, starting with a lowercase top level domain.
    static func isBundleID(_ text: Substring) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, let first = parts.first, first.count >= 2,
            first.allSatisfy({ $0.isASCII && $0.isLowercase })
        else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }

    // MARK: age

    /// The latest modification date of `url` and everything inside it.
    /// Nil for a symbolic link and when anything inside cannot be read. Links are never followed.
    static func newestChange(in url: URL) -> Date? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        guard type == S_IFDIR || type == S_IFREG else { return nil }
        var newest = date(info)
        guard type == S_IFDIR else { return newest }

        var failed = false
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: nil, options: [],
            errorHandler: { _, _ in
                failed = true
                return false
            })
        else { return nil }
        guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil else { return nil }
        while let next = enumerator.nextObject() as? URL {
            var child = stat()
            guard lstat(next.path, &child) == 0 else { return nil }
            newest = max(newest, date(child))
        }
        return failed ? nil : newest
    }

    private static func date(_ info: stat) -> Date {
        let modified = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9
        let created = TimeInterval(info.st_birthtimespec.tv_sec) + TimeInterval(info.st_birthtimespec.tv_nsec) / 1e9
        return Date(timeIntervalSince1970: max(modified, created))
    }
}

/// Lists what is running, for the orphan matcher.
enum OrphanRunningProcesses {
    static func list() throws -> [RunningApp] {
        NSWorkspace.shared.runningApplications.map {
            RunningApp(bundleID: $0.bundleIdentifier, name: $0.localizedName)
        }
    }
}
