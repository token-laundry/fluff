import Foundation
import Security

/// What is installed on this machine, as far as the orphan matcher needs to know it.
/// Everything is compared without letter case.
public struct OrphanInstalledApps: Sendable, Equatable {
    /// Bundle ids of installed apps, their helpers, extensions and other bundles.
    public let bundleIDs: Set<String>
    /// Developer team ids that signed an installed app.
    public let teamIDs: Set<String>
    /// App group names an installed app declares, such as `group.com.example.shared`.
    public let appGroups: Set<String>
    /// Names of installed Homebrew formulae.
    public let formulae: Set<String>
    /// The first two parts of every installed bundle id, such as `com.example`.
    let vendors: Set<String>

    public init(
        bundleIDs: Set<String>,
        teamIDs: Set<String> = [],
        appGroups: Set<String> = [],
        formulae: Set<String> = []
    ) {
        self.bundleIDs = Set(bundleIDs.map { $0.lowercased() })
        self.teamIDs = Set(teamIDs.map { $0.lowercased() })
        self.appGroups = Set(appGroups.map { $0.lowercased() })
        self.formulae = Set(formulae.map { $0.lowercased() })
        self.vendors = Set(self.bundleIDs.compactMap(Self.vendor))
    }

    /// The first two parts of a bundle id, or nil when it has fewer than two.
    static func vendor(of bundleID: String) -> String? {
        let parts = bundleID.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return parts[0] + "." + parts[1]
    }

    /// Whether data named after `bundleID` may belong to something installed.
    ///
    /// Errs on the side of yes: the id is installed, extends an installed id
    /// (`com.example.app.helper`), is extended by one (`com.example` for `com.example.app`),
    /// or shares its first two parts with one (`com.example.shared` next to `com.example.app`).
    public func mayOwn(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        if bundleIDs.contains(id) { return true }
        if let vendor = Self.vendor(of: id), vendors.contains(vendor) { return true }
        return bundleIDs.contains { id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }
    }

    /// Whether a part of `bundleID` is the name of an installed Homebrew formula.
    public func formulaOwns(_ bundleID: String) -> Bool {
        guard !formulae.isEmpty else { return false }
        return bundleID.lowercased().split(separator: ".").contains { formulae.contains(String($0)) }
    }
}

/// Where the orphan matcher learns what is installed and what is running.
/// Injected, so tests never depend on the machine they run on.
public struct OrphanSources: Sendable {
    /// The installed apps, or nil when the list cannot be built with confidence.
    /// The matcher then reports nothing.
    public var installedApps: @Sendable (any CommandRunning) async -> OrphanInstalledApps?
    /// The running applications. When it throws, the matcher reports nothing.
    public var runningApps: RunningAppsProvider
    /// The current time, for the age check.
    public var now: @Sendable () -> Date

    public init(
        installedApps: @escaping @Sendable (any CommandRunning) async -> OrphanInstalledApps?,
        runningApps: @escaping RunningAppsProvider,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.installedApps = installedApps
        self.runningApps = runningApps
        self.now = now
    }

    /// Reads this machine: Spotlight, the application folders, the Homebrew cellars and the process list.
    public static func system(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> OrphanSources {
        let scanner = OrphanAppScanner(home: home)
        return OrphanSources(
            installedApps: { runner in await scanner.installedApps(runner: runner) },
            runningApps: { try OrphanRunningProcesses.list() }
        )
    }
}

/// Builds the list of installed apps from Spotlight and from a direct scan of the application folders.
/// Only reads: directory listings, `Info.plist` files and code signatures.
public struct OrphanAppScanner: Sendable {
    /// Folders that must be readable for the direct scan to count as successful.
    public var requiredRoots: [URL]
    /// Folders scanned when they exist.
    public var optionalRoots: [URL]
    /// Homebrew cellars. Each subfolder is the name of an installed formula.
    public var cellars: [URL]
    /// Whether code signatures are read for team ids and app groups.
    public var readsSignatures: Bool

    /// Seconds Spotlight may take to answer.
    public static let spotlightTimeout: TimeInterval = 60
    static let spotlightAttribute = "kMDItemCFBundleIdentifier"
    static let spotlightCommand = Command(
        .path("/usr/bin/mdfind"),
        arguments: ["-attr", spotlightAttribute, "\(spotlightAttribute) == '*'"],
        timeout: spotlightTimeout
    )

    /// How many plain folders deep apps are looked for below a root.
    static let folderDepth = 4
    /// How deep nested bundles are looked for inside a bundle.
    static let bundleDepth = 8
    /// Folder extensions that mark a bundle with an `Info.plist`.
    static let bundleExtensions: Set<String> = [
        "app", "appex", "xpc", "plugin", "bundle", "framework", "prefpane", "saver", "qlgenerator",
        "mdimporter", "systemextension", "kext", "dext", "component", "driver",
    ]
    /// Folder extensions that never hold a nested bundle.
    static let skippedExtensions: Set<String> = ["lproj", "nib", "storyboardc", "xcassets", "docset"]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.init(
            requiredRoots: [URL(fileURLWithPath: "/Applications", isDirectory: true)],
            optionalRoots: [
                home.appendingPathComponent("Applications", isDirectory: true),
                URL(fileURLWithPath: "/System/Applications", isDirectory: true),
                URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
            ],
            cellars: [
                URL(fileURLWithPath: "/opt/homebrew/Cellar", isDirectory: true),
                URL(fileURLWithPath: "/usr/local/Cellar", isDirectory: true),
            ]
        )
    }

    public init(requiredRoots: [URL], optionalRoots: [URL] = [], cellars: [URL] = [], readsSignatures: Bool = true) {
        self.requiredRoots = requiredRoots
        self.optionalRoots = optionalRoots
        self.cellars = cellars
        self.readsSignatures = readsSignatures
    }

    /// The installed apps, or nil when neither Spotlight nor the direct scan produced a usable list.
    public func installedApps(runner: any CommandRunning) async -> OrphanInstalledApps? {
        let spotlight = await spotlightBundles(runner: runner)
        return await Task.detached(priority: .utility) { combine(spotlight: spotlight) }.value
    }

    func combine(spotlight: [(path: String, bundleID: String)]?) -> OrphanInstalledApps? {
        var found = Found()
        var scanSucceeded = !requiredRoots.isEmpty
        for root in requiredRoots where !scan(root, into: &found) { scanSucceeded = false }
        for root in optionalRoots { _ = scan(root, into: &found) }

        for entry in spotlight ?? [] {
            found.bundleIDs.insert(entry.bundleID)
            // Spotlight does not look inside bundles, so apps it found elsewhere are walked here.
            let url = URL(fileURLWithPath: entry.path, isDirectory: true)
            if url.pathExtension.lowercased() == "app", !found.visited.contains(url.path) {
                visitBundle(url, depth: 0, into: &found)
            }
        }

        guard scanSucceeded || spotlight != nil, !found.bundleIDs.isEmpty else { return nil }
        return OrphanInstalledApps(
            bundleIDs: found.bundleIDs, teamIDs: found.teamIDs, appGroups: found.appGroups, formulae: formulae())
    }

    // MARK: Spotlight

    /// Paths and bundle ids Spotlight knows, or nil when it is disabled, fails or knows nothing.
    func spotlightBundles(runner: any CommandRunning) async -> [(path: String, bundleID: String)]? {
        guard let output = try? await runner.runInBackground(Self.spotlightCommand), output.exitCode == 0 else {
            return nil
        }
        let entries = Self.parseSpotlight(output.stdout)
        return entries.isEmpty ? nil : entries
    }

    /// Reads lines of the form `<path>   kMDItemCFBundleIdentifier = <bundle id>`.
    static func parseSpotlight(_ text: String) -> [(path: String, bundleID: String)] {
        let separator = "   \(spotlightAttribute) = "
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let range = line.range(of: separator, options: .backwards) else { return nil }
            let path = String(line[..<range.lowerBound])
            let bundleID = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
            guard path.hasPrefix("/"), !bundleID.isEmpty, bundleID != "(null)" else { return nil }
            return (path, bundleID)
        }
    }

    // MARK: direct scan

    struct Found {
        var bundleIDs = Set<String>()
        var teamIDs = Set<String>()
        var appGroups = Set<String>()
        var visited = Set<String>()
    }

    /// Walks one application folder. False when the folder itself cannot be listed.
    func scan(_ root: URL, into found: inout Found) -> Bool {
        guard let entries = Self.children(of: root) else { return false }
        for entry in entries { visit(entry, folderDepth: 1, into: &found) }
        return true
    }

    private func visit(_ entry: Entry, folderDepth: Int, into found: inout Found) {
        let kind = entry.url.pathExtension.lowercased()
        if Self.bundleExtensions.contains(kind) {
            if entry.isSymlink {
                // A linked app counts as installed. Its contents are not walked.
                if let id = Self.bundleID(of: entry.url) { found.bundleIDs.insert(id) }
            } else if entry.isDirectory {
                visitBundle(entry.url, depth: 0, into: &found)
            }
        } else if entry.isDirectory, !entry.isSymlink, folderDepth < Self.folderDepth {
            for child in Self.children(of: entry.url) ?? [] {
                visit(child, folderDepth: folderDepth + 1, into: &found)
            }
        }
    }

    /// Records a bundle and every bundle nested inside it.
    func visitBundle(_ url: URL, depth: Int, into found: inout Found) {
        guard found.visited.insert(url.path).inserted else { return }
        if let id = Self.bundleID(of: url) { found.bundleIDs.insert(id) }
        if readsSignatures, let signature = Self.signature(of: url) {
            if let team = signature.team { found.teamIDs.insert(team) }
            found.appGroups.formUnion(signature.groups)
        }
        walkInside(url, depth: depth + 1, into: &found)
    }

    private func walkInside(_ directory: URL, depth: Int, into found: inout Found) {
        guard depth <= Self.bundleDepth else { return }
        for entry in Self.children(of: directory) ?? [] where entry.isDirectory && !entry.isSymlink {
            let kind = entry.url.pathExtension.lowercased()
            if Self.skippedExtensions.contains(kind) { continue }
            if Self.bundleExtensions.contains(kind) {
                visitBundle(entry.url, depth: depth, into: &found)
            } else {
                walkInside(entry.url, depth: depth + 1, into: &found)
            }
        }
    }

    struct Entry {
        let url: URL
        let isDirectory: Bool
        let isSymlink: Bool
    }

    /// The entries of `directory`, or nil when it cannot be listed.
    static func children(of directory: URL) -> [Entry]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return nil }
        return names.compactMap { name in
            let url = directory.appendingPathComponent(name)
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            let type = info.st_mode & S_IFMT
            return Entry(url: url, isDirectory: type == S_IFDIR, isSymlink: type == S_IFLNK)
        }
    }

    /// `CFBundleIdentifier` from the bundle's `Info.plist`.
    static func bundleID(of bundle: URL) -> String? {
        for relative in ["Contents/Info.plist", "Info.plist", "Resources/Info.plist"] {
            guard let data = try? Data(contentsOf: bundle.appendingPathComponent(relative)),
                let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                let id = plist["CFBundleIdentifier"] as? String, !id.isEmpty
            else { continue }
            return id
        }
        return nil
    }

    /// Team id and app groups from the bundle's code signature. Nothing is validated or executed.
    static func signature(of bundle: URL) -> (team: String?, groups: [String])? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess,
            let info = information as? [String: Any]
        else { return nil }
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        return (team, groups)
    }

    // MARK: Homebrew

    func formulae() -> Set<String> {
        var names = Set<String>()
        for cellar in cellars {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: cellar.path)) ?? []
            where !name.hasPrefix(".") {
                // `python@3.12` is the formula `python`.
                names.insert(String(name.split(separator: "@").first ?? Substring(name)))
            }
        }
        return names
    }
}
