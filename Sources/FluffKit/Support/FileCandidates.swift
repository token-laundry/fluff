import Foundation

/// What a file holds, told from its extension alone. The file is never opened for this.
public enum FileContentKind: String, Sendable, Codable, CaseIterable {
    case video
    case audio
    case image
    case archive
    case diskImage
    case document
    case other

    static let extensions: [FileContentKind: Set<String>] = [
        .video: ["mov", "mp4", "m4v", "mkv", "avi", "webm", "wmv", "flv", "mpg", "mpeg", "mts", "m2ts", "3gp", "braw", "r3d"],
        .audio: ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "ogg", "opus", "wma", "caf", "m4b"],
        .image: [
            "jpg", "jpeg", "png", "gif", "heic", "heif", "tif", "tiff", "bmp", "webp", "psd", "psb", "raw", "dng", "cr2", "cr3",
            "nef", "arw", "raf", "orf", "rw2", "svg", "exr",
        ],
        .archive: ["zip", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "zst", "7z", "rar", "jar", "war", "cpio", "lz4", "xip"],
        .diskImage: ["dmg", "iso", "img", "sparseimage", "vmdk", "vdi", "vhd", "vhdx", "qcow2", "toast", "cdr"],
        .document: [
            "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "rtf", "txt", "md", "csv", "epub", "mobi",
        ],
    ]

    /// The kind for a path extension, with or without the leading dot. Letter case is ignored.
    public init(pathExtension: String) {
        var name = pathExtension.lowercased()
        if name.hasPrefix(".") { name.removeFirst() }
        self = Self.extensions.first { $0.value.contains(name) }?.key ?? .other
    }

    public init(url: URL) {
        self.init(pathExtension: url.pathExtension)
    }
}

/// The user's own files in a scan result: what the Files lists and the duplicate finder start
/// from. It only reads the tree, never the disk.
public enum FileCandidates {
    /// The smallest file the scan tree lists by itself (`DiskScanner.Options.minNodeBytes`).
    /// Nothing below it can be found here, so a smaller minimum size is refused by the CLI.
    public static let scanFloorBytes: Int64 = DiskScanner.Options().minNodeBytes

    /// A directory with one of these extensions is a package: Finder shows it as one item and
    /// its files make no sense on their own. Nothing inside one is listed. Letter case is ignored.
    public static let packageExtensions: Set<String> = [
        // Code and bundles.
        "app", "bundle", "framework", "xcframework", "plugin", "appex", "kext", "xpc", "prefpane", "saver", "qlgenerator",
        "mdimporter", "component", "vst", "vst3", "docset", "dsym", "xcarchive", "xcodeproj", "xcworkspace", "playground",
        "xcassets", "scnassets", "pkg", "mpkg",
        // Libraries of Apple's media apps.
        "photoslibrary", "photolibrary", "aplibrary", "migratedphotolibrary", "musiclibrary", "tvlibrary", "imovielibrary",
        "fcpbundle", "theater", "logicx", "band", "garageband",
        // Documents saved as packages.
        "rtfd", "pages", "numbers", "key", "sparsebundle", "download",
        // Virtual machines.
        "vmwarevm", "pvm", "utm", "parallels",
    ]

    /// Whether a directory with this name is a package.
    public static func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return packageExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// The files of `tree` with at least `minimumBytes` allocated, in tree order.
    ///
    /// Left out, with everything inside: a rule match (`matched`), `Library` directly below
    /// `home`, a hidden directory (its name starts with a dot) and a package. Directories are
    /// never returned.
    public static func files(in tree: SizeTree, matched: [URL], home: URL, minimumBytes: Int64) -> [SizeNode] {
        let matchedPaths = Set(matched.map(\.comparablePath))
        let library = home.appendingPathComponent("Library").comparablePath
        var result: [SizeNode] = []

        func visit(_ node: SizeNode, isRoot: Bool) {
            // A directory is at least as large as any file in it, so a small one holds nothing.
            guard node.bytes >= minimumBytes else { return }
            let path = node.url.comparablePath
            if matchedPaths.contains(path) { return }
            guard node.isDirectory else {
                result.append(node)
                return
            }
            if !isRoot {
                let name = node.url.lastPathComponent
                if name.hasPrefix(".") || isPackage(name) || path == library { return }
            }
            for child in node.children { visit(child, isRoot: false) }
        }
        // A tree whose root already lies inside a match, a hidden directory, a package or
        // the Library has nothing to offer.
        guard !isExcluded(tree.root.url.deletingLastPathComponent(), matched: matchedPaths, home: home) else { return [] }
        visit(tree.root, isRoot: true)
        return result
    }

    /// Whether `directory` or one of its ancestors up to `home` is left out by the rules above.
    private static func isExcluded(_ directory: URL, matched: Set<String>, home: URL) -> Bool {
        let homePath = home.comparablePath
        let library = home.appendingPathComponent("Library").comparablePath
        var current = directory
        while current.isSameOrInside(home), current.comparablePath != homePath {
            let name = current.lastPathComponent
            if name.hasPrefix(".") || isPackage(name) || current.comparablePath == library || matched.contains(current.comparablePath) {
                return true
            }
            current = current.deletingLastPathComponent()
        }
        return false
    }
}

extension Sequence where Element == Finding {
    /// Every path a rule matched. Files at or below one of them belong to the rules.
    public var matchedURLs: [URL] { flatMap(\.items).map(\.url) }
}
