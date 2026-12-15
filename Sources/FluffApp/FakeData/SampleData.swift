import Foundation
import FluffKit

/// Fixed sample data for fake data mode. Names and paths are generic placeholders and do not
/// describe any real machine. Sizes here are sample values, not UI copy: screens still format
/// whatever the model holds.
enum SampleData {
    /// Placeholder home folder. Never read.
    static let homeURL = URL(fileURLWithPath: "/Users/sample", isDirectory: true)

    private static let gb: Int64 = 1_000_000_000
    private static let mb: Int64 = 1_000_000

    private static func daysAgo(_ days: Double) -> Date {
        Date.now.addingTimeInterval(-days * 86_400)
    }

    // MARK: Health

    static let healthReport = HealthReport(
        state: .tight,
        total: 500 * gb,
        free: 72 * gb,
        purgeable: 6 * gb,
        forecastDays: 24,
        smart: .verified,
        localSnapshotCount: 2,
        topGrowers: [
            Grower(id: "sample.container-images", name: "Container images", grownBytes: 8_200 * mb),
            Grower(id: "sample.build-cache", name: "Build cache", grownBytes: 3_100 * mb),
            Grower(id: "sample.ai-models", name: "Downloaded AI models", grownBytes: 1_400 * mb),
        ],
        trends: [
            GrowthTrend(
                id: "sample.container-images", name: "Container images", bytes: 22_400 * mb, grownBytes: 14_300 * mb,
                days: 28, steps: 9, risingSteps: 8),
            GrowthTrend(
                id: "sample.build-cache", name: "Build cache", bytes: 14_000 * mb, grownBytes: 6_900 * mb,
                days: 28, steps: 9, risingSteps: 7),
            GrowthTrend(
                id: "sample.ai-models", name: "Downloaded AI models", bytes: 18_500 * mb, grownBytes: 5_600 * mb,
                days: 28, steps: 9, risingSteps: 2),
        ]
    )

    // MARK: Scan tree

    private struct Spec {
        let name: String
        let bytes: Int64
        let modifiedDaysAgo: Double
        let children: [Spec]

        static func file(_ name: String, _ bytes: Int64, _ days: Double = 30) -> Spec {
            Spec(name: name, bytes: bytes, modifiedDaysAgo: days, children: [])
        }

        static func dir(_ name: String, _ days: Double = 10, _ children: [Spec]) -> Spec {
            Spec(name: name, bytes: 0, modifiedDaysAgo: days, children: children)
        }
    }

    private static let layout: [Spec] = [
        .dir("Library", 0, [
            .dir("Caches", 0, [
                .dir("sample-build", 0, [.file("cache.db", 14 * gb, 0)]),
                .dir("sample-package-manager", 2, [.file("downloads.bin", 1_700 * mb, 2)]),
                .dir("sample-app", 1, [.file("data.cache", 3_200 * mb, 1)]),
            ]),
            .dir("Containers", 5, [
                .dir("sample-container-runtime", 5, [.file("disk.img", 22_400 * mb, 5)]),
            ]),
            .dir("Application Support", 3, [
                .dir("Wallpaper Videos", 95, [.file("videos.pack", 56 * gb, 95)]),
                .dir("sample-models", 20, [.file("model.weights", 18_500 * mb, 20)]),
            ]),
        ]),
        .dir("Projects", 1, [
            .dir("old-website", 200, [
                .file("package.json", 4_000, 200),
                .dir("node_modules", 200, [.file("modules.pack", 6_300 * mb, 200)]),
            ]),
            .dir("old-dashboard", 120, [
                .file("package.json", 4_000, 120),
                .dir("node_modules", 120, [.file("modules.pack", 3_500 * mb, 120)]),
            ]),
            .dir("current-app", 0, [.file("sources.pack", 2_100 * mb, 0)]),
        ]),
        .dir("Downloads", 4, [
            .file("installer-1.dmg", 2_800 * mb, 160),
            .file("archive.zip", 900 * mb, 40),
        ]),
        .dir("Movies", 60, [.file("recording.mov", 31 * gb, 60)]),
        .dir("Documents", 2, [.file("notes.pack", 4_600 * mb, 2)]),
    ]

    private static func node(_ spec: Spec, in parent: URL, inode: inout UInt64) -> SizeNode {
        let isDirectory = !spec.children.isEmpty
        let url = parent.appendingPathComponent(spec.name, isDirectory: isDirectory)
        inode += 1
        let own = inode
        let children = spec.children
            .map { node($0, in: url, inode: &inode) }
            .sorted { $0.bytes > $1.bytes }
        let bytes = isDirectory ? children.reduce(0) { $0 + $1.bytes } : spec.bytes
        return SizeNode(
            url: url,
            isDirectory: isDirectory,
            bytes: bytes,
            inode: own,
            modified: daysAgo(spec.modifiedDaysAgo),
            children: children
        )
    }

    static var tree: SizeTree {
        var inode: UInt64 = 1_000
        let children = layout
            .map { node($0, in: homeURL, inode: &inode) }
            .sorted { $0.bytes > $1.bytes }
        let root = SizeNode(
            url: homeURL,
            isDirectory: true,
            bytes: children.reduce(0) { $0 + $1.bytes },
            inode: 1_000,
            modified: daysAgo(0),
            children: children
        )
        let skipped = [
            SkippedPath(url: homeURL.appendingPathComponent("Library/Protected Data"), reason: .permissionDenied),
            SkippedPath(url: homeURL.appendingPathComponent("Library/Private Data"), reason: .permissionDenied),
        ]
        return SizeTree(root: root, skipped: skipped, scannedAt: daysAgo(0))
    }

    // MARK: Duplicates

    /// A folder the sample guard treats as a git repository, so one copy shows as view only.
    static let trackedFolder = "/Projects/current-app/"

    private static func copy(_ relativePath: String, _ bytes: Int64, days: Double, inode: UInt64) -> DuplicateCopy {
        DuplicateCopy(
            url: homeURL.appendingPathComponent(relativePath), allocatedBytes: bytes,
            identity: FileStamp(inode: inode, size: bytes, modified: daysAgo(days)))
    }

    private static func group(_ digest: String, _ bytes: Int64, inode: UInt64, _ copies: [(String, Double)]) -> DuplicateGroup {
        DuplicateGroup(
            digest: digest, logicalBytes: bytes,
            copies: copies.enumerated().map { index, entry in
                copy(entry.0, bytes, days: entry.1, inode: inode + UInt64(index))
            })
    }

    /// What the pretend duplicate search finds. Sample values, like the tree.
    static var duplicates: DuplicateScanResult {
        DuplicateScanResult(
            groups: [
                group("sample-recording", 31 * gb, inode: 5_000, [
                    ("Documents/Archive/recording.mov", 400),
                    ("Movies/Exports/recording copy.mov", 12),
                    ("Movies/recording.mov", 60),
                ]),
                group("sample-installer", 2_800 * mb, inode: 5_010, [
                    ("Downloads/installer-1 (1).dmg", 150),
                    ("Downloads/installer-1.dmg", 160),
                    ("Projects/current-app/vendor/installer.dmg", 90),
                ]),
                group("sample-archive", 900 * mb, inode: 5_020, [
                    ("Downloads/archive.zip", 40),
                    ("Projects/backups/archive.zip", 35),
                ]),
            ],
            skipped: [
                DuplicateSkippedFile(url: homeURL.appendingPathComponent("Movies/shared-clip.mov"), reason: .dataless),
                DuplicateSkippedFile(url: homeURL.appendingPathComponent("Projects/vm/disk.img"), reason: .unreadable),
            ])
    }

    // MARK: Findings

    private static func item(_ relativePath: String, _ bytes: Int64, days: Double) -> Item {
        Item(
            url: homeURL.appendingPathComponent(relativePath),
            bytes: bytes,
            inode: nil,
            modified: daysAgo(days)
        )
    }

    private static func finding(_ rule: Rule, items: [Item], bytes: Int64? = nil, lastUsedDaysAgo: Double?) -> Finding {
        Finding(
            rule: rule,
            items: items,
            bytes: bytes ?? items.reduce(0) { $0 + $1.bytes },
            lastUsed: lastUsedDaysAgo.map(daysAgo),
            preselected: rule.tier == .safe
        )
    }

    static var findings: [Finding] {
        [
            finding(
                Rule(
                    id: "sample.build-cache",
                    name: "Build cache",
                    category: .languages,
                    tier: .safe,
                    detect: Detect(kind: .paths, paths: ["~/Library/Caches/sample-build"]),
                    remove: Removal(kind: .command, command: ["sample-tool", "clean", "-cache"], fallback: .delete),
                    why: "Compiled package cache. The build tool recreates it on the next build.",
                    restore: "Automatic. The first build after cleanup is slower."
                ),
                items: [item("Library/Caches/sample-build", 14 * gb, days: 0)],
                lastUsedDaysAgo: 0
            ),
            finding(
                Rule(
                    id: "sample.package-downloads",
                    name: "Package manager downloads",
                    category: .packageManagers,
                    tier: .safe,
                    detect: Detect(kind: .paths, paths: ["~/Library/Caches/sample-package-manager"]),
                    remove: Removal(kind: .delete),
                    why: "Downloaded archives that were already installed.",
                    restore: "Downloaded again only if a package is reinstalled."
                ),
                items: [item("Library/Caches/sample-package-manager", 1_700 * mb, days: 2)],
                lastUsedDaysAgo: 2
            ),
            finding(
                Rule(
                    id: "sample.app-cache",
                    name: "App cache",
                    category: .apps,
                    tier: .safe,
                    detect: Detect(kind: .paths, paths: ["~/Library/Caches/sample-app"]),
                    remove: Removal(kind: .delete),
                    why: "Temporary data the app can fetch or compute again.",
                    restore: "Automatic. The app may start slower once."
                ),
                items: [item("Library/Caches/sample-app", 3_200 * mb, days: 1)],
                lastUsedDaysAgo: 1
            ),
            finding(
                Rule(
                    id: "sample.container-images",
                    name: "Container images",
                    category: .containers,
                    tier: .review,
                    detect: Detect(kind: .command, command: ["sample-container", "system", "df"]),
                    remove: Removal(kind: .command, command: ["sample-container", "image", "prune", "--all"]),
                    why: "Images not used by any container.",
                    restore: "Pulled again the next time a container needs them."
                ),
                items: [],
                bytes: 22_400 * mb,
                lastUsedDaysAgo: 5
            ),
            finding(
                Rule(
                    id: "sample.container-volumes",
                    name: "Unused container volumes",
                    category: .containers,
                    tier: .review,
                    detect: Detect(kind: .command, command: ["sample-container", "system", "df"]),
                    remove: Removal(kind: .command, command: ["sample-container", "volume", "prune", "--all"]),
                    why: "Volumes no container uses. They often hold database data, so check them first.",
                    restore: "Not automatic. A new container starts with an empty volume.",
                    dataLoss: "Everything stored in the removed volumes is deleted for good."
                ),
                items: [],
                bytes: 4_800 * mb,
                lastUsedDaysAgo: nil
            ),
            finding(
                Rule(
                    id: "sample.wallpaper-videos",
                    name: "Wallpaper videos",
                    category: .system,
                    tier: .review,
                    detect: Detect(kind: .paths, paths: ["~/Library/Application Support/Wallpaper Videos"]),
                    remove: Removal(kind: .trash),
                    why: "Downloaded screen saver and wallpaper videos.",
                    restore: "Downloaded again when the wallpaper is selected."
                ),
                items: [item("Library/Application Support/Wallpaper Videos", 56 * gb, days: 95)],
                lastUsedDaysAgo: 95
            ),
            finding(
                Rule(
                    id: "sample.ai-models",
                    name: "Downloaded AI models",
                    category: .ai,
                    tier: .review,
                    detect: Detect(kind: .paths, paths: ["~/Library/Application Support/sample-models"]),
                    remove: Removal(kind: .trash),
                    why: "Model weights that can be downloaded again.",
                    restore: "Downloaded again on next use. Large download."
                ),
                items: [item("Library/Application Support/sample-models", 18_500 * mb, days: 20)],
                lastUsedDaysAgo: 20
            ),
            finding(
                Rule(
                    id: "sample.stale-node-modules",
                    name: "Stale project dependencies",
                    category: .languages,
                    tier: .review,
                    detect: Detect(kind: .artifact, names: ["node_modules"], markers: ["package.json"], staleDays: 90),
                    remove: Removal(kind: .trash),
                    why: "Dependencies of projects untouched for months.",
                    restore: "Reinstalled by the package manager when the project is opened again."
                ),
                items: [
                    item("Projects/old-website/node_modules", 6_300 * mb, days: 200),
                    item("Projects/old-dashboard/node_modules", 3_500 * mb, days: 120),
                ],
                lastUsedDaysAgo: 120
            ),
        ]
    }
}
