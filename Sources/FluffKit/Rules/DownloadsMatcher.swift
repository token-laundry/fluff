import Foundation

/// Finds old files in `~/Downloads` by extension and age.
///
/// Only files directly in the folder are looked at, never subfolders. Names and sizes come from
/// the scan tree. Files the tree does not hold (smaller than its cut-off, or a quick scan) are
/// listed and sized through `sizer`, which reads one directory and never walks.
///
/// A file is old when both its modification time and the time it was added to the folder are at
/// least the rule's `minAgeDays` back, so a download from yesterday of a file built last year is
/// not old. Extensions are compared without regard to letter case.
public struct DownloadsMatcher: Sendable {
    /// Minimum age in days unless the rule says otherwise.
    public static let defaultMinAgeDays = 30

    public let home: URL
    public let ignore: IgnoreList
    public let sizer: any PathSizing
    /// When the file was added to its folder, or nil when unknown.
    public let addedDate: @Sendable (URL) -> Date?

    public init(
        home: URL,
        ignore: IgnoreList = .empty,
        sizer: any PathSizing = FileSystemPathSizer(),
        addedDate: @escaping @Sendable (URL) -> Date? = DownloadsMatcher.addedToDirectoryDate
    ) {
        self.home = home
        self.ignore = ignore
        self.sizer = sizer
        self.addedDate = addedDate
    }

    /// Reads the date from file metadata. Nothing is opened.
    public static let addedToDirectoryDate: @Sendable (URL) -> Date? = { url in
        (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
    }

    /// The finding of `rule`, or nil when nothing old enough matches. `now` is the time ages are measured against.
    public func finding(for rule: Rule, in tree: SizeTree, now: Date) async -> Finding? {
        guard rule.detect.kind == .downloads else { return nil }
        let extensions = Set(
            (rule.detect.extensions ?? [])
                .map { ($0.hasPrefix(".") ? String($0.dropFirst()) : $0).lowercased() }
                .filter { !$0.isEmpty })
        guard !extensions.isEmpty else { return nil }
        let minAgeDays = max(0, rule.detect.minAgeDays ?? Self.defaultMinAgeDays)
        let cutoff = now.addingTimeInterval(-TimeInterval(minAgeDays) * 86_400)

        let folder = home.appendingPathComponent("Downloads", isDirectory: true)
        let nodes = Dictionary(
            (tree.node(at: folder)?.children ?? []).map { ($0.url.lastPathComponent, $0) },
            uniquingKeysWith: { first, _ in first })
        var names = Set(nodes.keys)
        names.formUnion(await sizer.childNames(of: folder))

        var items: [Item] = []
        var newest: Date?
        for name in names.sorted() where Self.hasExtension(name, in: extensions) {
            let url = folder.appendingPathComponent(name)
            guard !ignore.ignores(url, home: home) else { continue }
            let item: Item
            if let node = nodes[name] {
                guard !node.isDirectory else { continue }
                item = Item(url: node.url, bytes: node.bytes, inode: node.inode, modified: node.modified)
            } else {
                guard !Self.isDirectory(url), let sized = await sizer.item(at: url) else { continue }
                item = sized
            }
            let dates = [item.modified, addedDate(item.url)].compactMap { $0 }
            guard let reference = dates.max(), reference <= cutoff else { continue }
            items.append(item)
            newest = max(newest ?? reference, reference)
        }

        let bytes = items.reduce(0) { $0 + $1.bytes }
        guard bytes > 0 else { return nil }
        if let minSize = rule.minSize.flatMap(ByteSize.parse), bytes < minSize { return nil }
        items.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.url.path < $1.url.path }
        return Finding(rule: rule, items: items, bytes: bytes, lastUsed: newest, preselected: rule.tier == .safe)
    }

    /// Whether the part after the last dot of `name` is one of `extensions`. A name without a dot never matches.
    static func hasExtension(_ name: String, in extensions: Set<String>) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1, let last = parts.last else { return false }
        return extensions.contains(last.lowercased())
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}

extension RuleEngine {
    /// The downloads matcher for this engine.
    var downloadsMatcher: DownloadsMatcher {
        DownloadsMatcher(home: home, ignore: ignore, sizer: sizer)
    }
}
