import Foundation
import Testing

@testable import FluffKit

/// One row of the guard table: build a fixture, ask the guard, compare the reason.
/// `expected == nil` means the target must be allowed.
struct GuardCase {
    let name: String
    let expected: RefusalReason?
    let run: (FakeHome) throws -> GuardDecision

    init(_ name: String, _ expected: RefusalReason?, _ run: @escaping (FakeHome) throws -> GuardDecision) {
        self.name = name
        self.expected = expected
        self.run = run
    }
}

private let slack = RunningApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
private let spotify = RunningApp(bundleID: "com.spotify.client", name: "Spotify")
private let chrome = RunningApp(bundleID: "com.google.Chrome", name: "Google Chrome")
private let nameless = RunningApp(bundleID: nil, name: nil)

@Suite struct GuardTests {
    static func runTable(_ cases: [GuardCase]) throws {
        for row in cases {
            let fixture = try FakeHome()
            let decision = try row.run(fixture)
            #expect(decision.reason == row.expected, "\(row.name): got \(decision)")
            #expect(decision.isAllowed == (row.expected == nil), "\(row.name): got \(decision)")
        }
    }

    // MARK: - Allowed

    @Test func allowsTargetsInsideARuleRoot() throws {
        try Self.runTable([
            GuardCase("rule root itself", nil) { f in
                f.decide(try f.dir(f.h("Library/Caches/go-build")), Rules.caches, kind: .directory)
            },
            GuardCase("file below the root", nil) { f in
                f.decide(try f.file(f.h("Library/Caches/go-build/ab/object")), Rules.caches, kind: .file)
            },
            GuardCase("glob root", nil) { f in
                f.decide(try f.dir(f.h("Library/Caches/com.example.app.ShipIt")), Rules.caches)
            },
            GuardCase("trailing slash, doubled slash and dot", nil) { f in
                try f.dir(f.h("Library/Caches/go-build"))
                return f.decide(f.h("Library//Caches/./go-build/"), Rules.caches)
            },
            GuardCase("dot-dot that stays inside the root", nil) { f in
                try f.dir(f.h("Library/Caches/go-build/a/b"))
                return f.decide(f.h("Library/Caches/go-build/a/b/../../a"), Rules.caches)
            },
            GuardCase("downloads file with a listed extension", nil) { f in
                f.decide(try f.file(f.h("Downloads/Installer.DMG")), Rules.downloads, with: f.makeGuard(caseSensitive: false))
            },
            GuardCase("downloads file compared exactly", nil) { f in
                f.decide(try f.file(f.h("Downloads/archive.zip")), Rules.downloads, with: f.makeGuard(caseSensitive: true))
            },
            GuardCase("artifact directory next to its marker", nil) { f in
                try f.file(f.h("work/app/package.json"))
                return f.decide(try f.dir(f.h("work/app/node_modules")), Rules.artifact)
            },
            GuardCase("named directory inside an artifact", nil) { f in
                let rule = Rules.make("test.sub", Detect(kind: .artifact, names: [".terraform"], markers: [".terraform.lock.hcl"], subpaths: ["providers"]))
                try f.file(f.h("work/stack/.terraform.lock.hcl"))
                return f.decide(try f.dir(f.h("work/stack/.terraform/providers")), rule)
            },
            GuardCase("artifact directory next to a suffix marker", nil) { f in
                let rule = Rules.make("test.suffix", Detect(kind: .artifact, names: ["bin", "obj"], markers: ["*.csproj", "*.fsproj"]))
                try f.file(f.h("work/api/Api.fsproj"))
                return f.decide(try f.dir(f.h("work/api/obj")), rule)
            },
            GuardCase("artifact rule without markers", nil) { f in
                let rule = Rules.make("test.bare", Detect(kind: .artifact, names: ["DerivedData"]))
                return f.decide(try f.dir(f.h("work/DerivedData")), rule)
            },
            GuardCase("orphaned app data", nil) { f in
                f.decide(try f.dir(f.h("Library/Caches/com.example.gone")), Rules.orphan)
            },
            GuardCase("app cache while another app runs", nil) { f in
                let rule = Rules.paths("~/Library/Caches/com.spotify.client")
                let guardUnderTest = f.makeGuard(apps: .success([slack, nameless]))
                return f.decide(try f.dir(f.h("Library/Caches/com.spotify.client")), rule, with: guardUnderTest)
            },
            GuardCase("app cache while the app runs and the rule is marked safe", nil) { f in
                let rule = Rules.paths("~/Library/Caches/com.spotify.client")
                let guardUnderTest = f.makeGuard(apps: .failure(TestFailure()), safe: [rule.id])
                return f.decide(try f.dir(f.h("Library/Caches/com.spotify.client")), rule, with: guardUnderTest)
            },
        ])
    }

    @Test func reportsTheRealPathForAllowedTargets() throws {
        let f = try FakeHome()
        try f.file(f.h("Library/Caches/go-build/real/object"))
        try f.link(f.h("Library/Caches/go-build/inner"), to: "real")
        try f.link(f.base + "/alias", to: "home")

        // An intermediate symlink that stays inside the root is resolved, not refused.
        let through = f.decide(f.h("Library/Caches/go-build/inner/object"), Rules.caches)
        #expect(through.resolvedPath == f.realHome + "/Library/Caches/go-build/real/object")

        // A symlink that is the target itself is allowed when it points back into the root,
        // and the reported path is the link, never its destination.
        let itself = f.decide(f.h("Library/Caches/go-build/inner"), Rules.caches, kind: .symlink)
        #expect(itself.resolvedPath == f.realHome + "/Library/Caches/go-build/inner")

        // Home reached under another spelling, the way a firmlinked path reaches it.
        let aliased = f.decide(f.base + "/alias/Library/Caches/go-build/real", Rules.caches)
        #expect(aliased.resolvedPath == f.realHome + "/Library/Caches/go-build/real")

        // The guard configured with the other spelling of home gives the same answer.
        let other = f.makeGuard(home: f.base + "/alias")
        #expect(f.decide(f.h("Library/Caches/go-build/real"), Rules.caches, with: other).isAllowed)
    }

    @Test func comparesRuleRootsTheWayTheVolumeDoes() throws {
        let f = try FakeHome()
        try f.dir(f.h("Library/Caches/go-build"))
        let shouted = f.h("LIBRARY/CACHES/GO-BUILD")
        let volumeIsCaseSensitive = pathconf(f.home, _PC_CASE_SENSITIVE) != 0

        // Left to itself the guard follows the volume. On a case-sensitive volume the
        // shouted path does not exist at all.
        let automatic = f.decide(shouted, Rules.caches)
        #expect(automatic.reason == (volumeIsCaseSensitive ? .identityChanged : nil))

        // Told to compare exactly, a differently spelled path is outside the root.
        let strict = f.decide(shouted, Rules.caches, inode: .some(1), with: f.makeGuard(caseSensitive: true))
        #expect(strict.reason == (volumeIsCaseSensitive ? .identityChanged : .outsideRuleRoot))
        #expect(f.decide(f.h("Library/Caches/go-build"), Rules.caches, with: f.makeGuard(caseSensitive: true)).isAllowed)
    }

    // MARK: - Refused, one table per reason

    @Test func refusesOutsideHome() throws {
        try Self.runTable([
            GuardCase("empty path", .outsideHome) { f in f.decide("", Rules.caches) },
            GuardCase("relative path", .outsideHome) { f in f.decide("Library/Caches/go-build", Rules.caches) },
            GuardCase("path with a NUL byte", .outsideHome) { f in
                try f.dir(f.h("Library/Caches/go-build"))
                return f.decide(f.h("Library/Caches/go-build") + "\0/../../..", Rules.caches, inode: .some(1))
            },
            GuardCase("home itself", .outsideHome) { f in f.decide(f.home, Rules.caches) },
            GuardCase("home with a trailing slash", .outsideHome) { f in f.decide(f.home + "/", Rules.caches) },
            GuardCase("parent of home", .outsideHome) { f in f.decide(f.base, Rules.caches) },
            GuardCase("filesystem root", .outsideHome) { f in f.decide("/", Rules.caches) },
            GuardCase("file outside home", .outsideHome) { f in f.decide(try f.file(f.o("file")), Rules.caches) },
            GuardCase("dot-dot out of home", .outsideHome) { f in
                try f.dir(f.h("Library/Caches/go-build"))
                try f.file(f.o("file"))
                return f.decide(f.h("Library/Caches/go-build/../../../../outside/file"), Rules.caches)
            },
            GuardCase("dot-dot back to home itself", .outsideHome) { f in
                try f.dir(f.h("Library/Caches/go-build"))
                return f.decide(f.h("Library/Caches/go-build/../../.."), Rules.caches)
            },
            GuardCase("home does not exist", .outsideHome) { f in
                let path = try f.dir(f.h("Library/Caches/go-build"))
                return f.decide(path, Rules.caches, with: f.makeGuard(home: f.base + "/missing"))
            },
            GuardCase("home is a file", .outsideHome) { f in
                let path = try f.dir(f.h("Library/Caches/go-build"))
                return f.decide(path, Rules.caches, with: f.makeGuard(home: try f.file(f.o("not-a-home"))))
            },
            GuardCase("home is the filesystem root", .outsideHome) { f in
                let path = try f.dir(f.h("Library/Caches/go-build"))
                return f.decide(path, Rules.paths("~/*"), with: f.makeGuard(home: "/"))
            },
        ])
    }

    @Test func refusesOutsideRuleRoot() throws {
        try Self.runTable([
            GuardCase("parent of a rule root", .outsideRuleRoot) { f in
                try f.dir(f.h(".npm/_cacache"))
                return f.decide(f.h(".npm"), Rules.caches)
            },
            GuardCase("sibling of a rule root", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("Library/Caches/other")), Rules.caches)
            },
            GuardCase("dot-dot from the root to its sibling", .outsideRuleRoot) { f in
                try f.dir(f.h("Library/Caches/go-build"))
                try f.dir(f.h("Library/Caches/other"))
                return f.decide(f.h("Library/Caches/go-build/../other"), Rules.caches)
            },
            GuardCase("name that only starts like the root", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("Library/Caches/go-build-backup")), Rules.caches)
            },
            GuardCase("rule without paths", .outsideRuleRoot) { f in
                let rule = Rules.make("test.empty", Detect(kind: .paths))
                return f.decide(try f.dir(f.h("Library/Caches/go-build")), rule)
            },
            GuardCase("pattern that is not under home", .outsideRuleRoot) { f in
                let path = try f.dir(f.h("scratch"))
                return f.decide(path, Rules.paths(path, "scratch", "/", "~", "~/"))
            },
            GuardCase("pattern with dot-dot", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("scratch")), Rules.paths("~/scratch/../scratch", "~/./scratch"))
            },
            GuardCase("pattern that starts with a wildcard", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("scratch")), Rules.paths("~/*", "~/?cratch", "~/[s]cratch"))
            },
            GuardCase("command rule asked about a path", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("scratch")), Rules.command)
            },
            GuardCase("downloads file with another extension", .outsideRuleRoot) { f in
                f.decide(try f.file(f.h("Downloads/notes.txt")), Rules.downloads)
            },
            GuardCase("downloads file without an extension", .outsideRuleRoot) { f in
                f.decide(try f.file(f.h("Downloads/dmg")), Rules.downloads)
            },
            GuardCase("downloads file in a subfolder", .outsideRuleRoot) { f in
                f.decide(try f.file(f.h("Downloads/old/a.dmg")), Rules.downloads)
            },
            GuardCase("downloads extension outside Downloads", .outsideRuleRoot) { f in
                f.decide(try f.file(f.h("Other/a.dmg")), Rules.downloads)
            },
            GuardCase("downloads rule without extensions", .outsideRuleRoot) { f in
                let rule = Rules.make("test.any", Detect(kind: .downloads))
                return f.decide(try f.file(f.h("Downloads/a.dmg")), rule)
            },
            GuardCase("dotfile reached only through a star", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("Library/Caches/.hidden.ShipIt")), Rules.caches)
            },
            GuardCase("artifact with another name", .outsideRuleRoot) { f in
                try f.file(f.h("work/app/package.json"))
                return f.decide(try f.dir(f.h("work/app/vendor")), Rules.artifact)
            },
            GuardCase("artifact itself when the rule names directories inside it", .outsideRuleRoot) { f in
                let rule = Rules.make("test.sub", Detect(kind: .artifact, names: [".terraform"], markers: [".terraform.lock.hcl"], subpaths: ["providers"]))
                try f.file(f.h("work/stack/.terraform.lock.hcl"))
                return f.decide(try f.dir(f.h("work/stack/.terraform")), rule)
            },
            GuardCase("other directory inside the artifact", .outsideRuleRoot) { f in
                let rule = Rules.make("test.sub", Detect(kind: .artifact, names: [".terraform"], markers: [".terraform.lock.hcl"], subpaths: ["providers"]))
                try f.file(f.h("work/stack/.terraform.lock.hcl"))
                return f.decide(try f.dir(f.h("work/stack/.terraform/modules")), rule)
            },
            GuardCase("artifact without its marker", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("work/app/node_modules")), Rules.artifact)
            },
            GuardCase("artifact without a file for its suffix marker", .outsideRuleRoot) { f in
                let rule = Rules.make("test.suffix", Detect(kind: .artifact, names: ["bin", "obj"], markers: ["*.csproj"]))
                try f.file(f.h("work/api/.csproj"))
                try f.file(f.h("work/api/Api.csproj.user"))
                try f.file(f.h("work/api/src/Api.csproj"))
                return f.decide(try f.dir(f.h("work/api/bin")), rule)
            },
            GuardCase("artifact rule with a glob that is not a suffix marker", .outsideRuleRoot) { f in
                let rule = Rules.make("test.glob", Detect(kind: .artifact, names: ["bin"], markers: ["*"]))
                try f.file(f.h("work/api/Api.csproj"))
                return f.decide(try f.dir(f.h("work/api/bin")), rule)
            },
            GuardCase("something inside an artifact", .outsideRuleRoot) { f in
                try f.file(f.h("work/app/package.json"))
                return f.decide(try f.dir(f.h("work/app/node_modules/left-pad")), Rules.artifact)
            },
            GuardCase("artifact rule without names", .outsideRuleRoot) { f in
                let rule = Rules.make("test.nameless", Detect(kind: .artifact))
                return f.decide(try f.dir(f.h("work/app/node_modules")), rule)
            },
            GuardCase("orphan below the app folder", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("Library/Caches/com.example.gone/sub")), Rules.orphan)
            },
            GuardCase("orphan outside the app data folders", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("Library/Fonts/com.example.gone")), Rules.orphan)
            },
            GuardCase("orphan outside Library", .outsideRuleRoot) { f in
                f.decide(try f.dir(f.h("Other/Caches/com.example.gone")), Rules.orphan)
            },
        ])
    }

    /// A real home has the protected directories. Sharing a parent such as `Library` with one
    /// of them must not make a rule's own location protected.
    @Test func allowsRuleRootsNextToExistingProtectedLocations() throws {
        let f = try FakeHome()
        for entry in GuardDenylist.standard.subtrees {
            try f.dir(f.h(entry))
        }
        let cache = f.decide(try f.dir(f.h("Library/Caches/go-build")), Rules.caches, kind: .directory)
        #expect(cache.reason == nil)
        let appData = Rules.paths("~/Library/Application Support/example/Cache")
        let support = f.decide(try f.dir(f.h("Library/Application Support/example/Cache")), appData, kind: .directory)
        #expect(support.reason == nil)
        let npm = f.decide(try f.dir(f.h(".npm/_cacache")), Rules.caches, kind: .directory)
        #expect(npm.reason == nil)

        // The protected directories themselves, and what is inside them, stay refused.
        let keychains = f.decide(f.h("Library/Keychains"), Rules.paths("~/Library/Keychains"), kind: .directory)
        #expect(keychains.reason == .denylisted)
        let mail = f.decide(try f.file(f.h("Library/Mail/V10/box")), Rules.paths("~/Library/Mail"), kind: .file)
        #expect(mail.reason == .denylisted)
    }

    @Test func refusesDenylisted() throws {
        var rows: [GuardCase] = []
        // Every protected directory, addressed directly and by something inside it,
        // under a rule that claims exactly that location.
        for entry in GuardDenylist.standard.subtrees {
            rows.append(GuardCase("\(entry) itself", .denylisted) { f in
                f.decide(try f.dir(f.h(entry)), Rules.paths("~/" + entry))
            })
            rows.append(GuardCase("inside \(entry)", .denylisted) { f in
                f.decide(try f.file(f.h(entry + "/sub/file")), Rules.paths("~/" + entry))
            })
        }
        for entry in GuardDenylist.standard.exact {
            rows.append(GuardCase("\(entry) itself", .denylisted) { f in
                f.decide(try f.dir(f.h(entry)), Rules.paths("~/" + entry))
            })
        }
        rows += [
            GuardCase("protected directory in other letter case", .denylisted) { f in
                f.decide(try f.file(f.h("documents/file")), Rules.paths("~/documents"), with: f.makeGuard(caseSensitive: true))
            },
            GuardCase("directory that contains a protected one", .denylisted) { f in
                let denylist = GuardDenylist(subtrees: ["work/secret/keys"], exact: [], componentNames: [])
                try f.dir(f.h("work/secret"))
                return f.decide(f.h("work/secret"), Rules.paths("~/work"), with: f.makeGuard(denylist: denylist))
            },
            GuardCase(".git directory", .denylisted) { f in
                f.decide(try f.dir(f.h("work/app/.git")), Rules.paths("~/work"))
            },
            GuardCase("inside a .git directory", .denylisted) { f in
                f.decide(try f.file(f.h("work/app/.git/objects/ab/cd")), Rules.paths("~/work"))
            },
            GuardCase(".git in other letter case", .denylisted) { f in
                f.decide(try f.file(f.h("work/app/.GIT/config")), Rules.paths("~/work"))
            },
            GuardCase("Mobile Documents anywhere", .denylisted) { f in
                f.decide(try f.file(f.h("elsewhere/Mobile Documents/file")), Rules.paths("~/elsewhere"))
            },
            GuardCase("protected directory reached through its real location", .denylisted) { f in
                try f.file(f.h("data/docs/file"))
                try f.link(f.h("Documents"), to: "data/docs")
                return f.decide(f.h("data/docs/file"), Rules.paths("~/data"))
            },
            GuardCase("directory that holds a protected directory's real location", .denylisted) { f in
                try f.file(f.h("data/docs/file"))
                try f.link(f.h("Documents"), to: f.h("data/docs"))
                return f.decide(f.h("data"), Rules.paths("~/data"))
            },
            GuardCase("symlink target that points into a protected directory", .denylisted) { f in
                try f.file(f.h("Documents/file"))
                let link = try f.link(f.h("Library/Caches/go-build/docs"), to: f.h("Documents/file"))
                return f.decide(link, Rules.caches)
            },
            GuardCase("dot-dot into a protected directory", .denylisted) { f in
                try f.dir(f.h("Library/Caches/go-build"))
                try f.file(f.h(".ssh/id_test"))
                return f.decide(f.h("Library/Caches/go-build/../../../.ssh/id_test"), Rules.caches)
            },
        ]
        try Self.runTable(rows)
    }

    @Test func refusesSymlinkEscapes() throws {
        try Self.runTable([
            GuardCase("component inside the root points outside home", .symlinkEscape) { f in
                try f.file(f.o("victim/file"))
                try f.link(f.h("Library/Caches/go-build/out"), to: f.o("victim"))
                return f.decide(f.h("Library/Caches/go-build/out/file"), Rules.caches)
            },
            GuardCase("component inside the root points elsewhere in home", .symlinkEscape) { f in
                try f.file(f.h("projects/file"))
                try f.link(f.h("Library/Caches/go-build/out"), to: "../../../projects")
                return f.decide(f.h("Library/Caches/go-build/out/file"), Rules.caches)
            },
            GuardCase("rule root is a symlink to outside home", .symlinkEscape) { f in
                try f.dir(f.o("npm/_cacache"))
                try f.link(f.h(".npm"), to: f.o("npm"))
                return f.decide(f.h(".npm/_cacache"), Rules.caches)
            },
            GuardCase("rule root is a symlink to elsewhere in home", .symlinkEscape) { f in
                try f.dir(f.h("projects/_cacache"))
                try f.link(f.h(".npm"), to: "projects")
                return f.decide(f.h(".npm/_cacache"), Rules.caches)
            },
            GuardCase("component above the root points elsewhere", .symlinkEscape) { f in
                try f.dir(f.h("projects/Caches/go-build"))
                try f.link(f.h("Library"), to: "projects")
                return f.decide(f.h("Library/Caches/go-build"), Rules.caches)
            },
            GuardCase("target is a symlink to outside home", .symlinkEscape) { f in
                try f.dir(f.o("victim"))
                return f.decide(try f.link(f.h("Library/Caches/go-build"), to: f.o("victim")), Rules.caches)
            },
            GuardCase("target is a symlink to elsewhere in home", .symlinkEscape) { f in
                try f.dir(f.h("projects"))
                return f.decide(try f.link(f.h("Library/Caches/go-build/out"), to: f.h("projects")), Rules.caches)
            },
            GuardCase("target is a symlink to home itself", .symlinkEscape) { f in
                f.decide(try f.link(f.h("Library/Caches/go-build/out"), to: f.home), Rules.caches)
            },
            GuardCase("target is a dangling symlink", .symlinkEscape) { f in
                f.decide(try f.link(f.h("Library/Caches/go-build/out"), to: "nowhere"), Rules.caches)
            },
            GuardCase("target is a symlink loop", .symlinkEscape) { f in
                try f.link(f.h("Library/Caches/go-build/a"), to: "b")
                return f.decide(try f.link(f.h("Library/Caches/go-build/b"), to: "a"), Rules.caches)
            },
            GuardCase("path runs through a symlink loop", .symlinkEscape) { f in
                try f.link(f.h("Library/Caches/go-build/a"), to: "b")
                try f.link(f.h("Library/Caches/go-build/b"), to: "a")
                return f.decide(f.h("Library/Caches/go-build/a/file"), Rules.caches, inode: .some(1))
            },
        ])
    }

    @Test func refusesChangedIdentity() throws {
        try Self.runTable([
            GuardCase("inode differs from the scan", .identityChanged) { f in
                let path = try f.dir(f.h("Library/Caches/go-build"))
                return f.decide(path, Rules.caches, inode: .some(f.inode(path)! + 1))
            },
            GuardCase("scan recorded no inode", .identityChanged) { f in
                f.decide(try f.dir(f.h("Library/Caches/go-build")), Rules.caches, inode: .some(nil))
            },
            GuardCase("directory where the scan saw a file", .identityChanged) { f in
                f.decide(try f.dir(f.h("Library/Caches/go-build")), Rules.caches, kind: .file)
            },
            GuardCase("target is gone", .identityChanged) { f in
                try f.dir(f.h("Library/Caches"))
                return f.decide(f.h("Library/Caches/go-build"), Rules.caches, inode: .some(1))
            },
            GuardCase("path continues below a file", .identityChanged) { f in
                try f.file(f.h("Library/Caches/go-build/file"))
                return f.decide(f.h("Library/Caches/go-build/file/more"), Rules.caches, inode: .some(1))
            },
            GuardCase("target is a named pipe", .identityChanged) { f in
                let path = try f.dir(f.h("Library/Caches/go-build")) + "/pipe"
                #expect(mkfifo(path, 0o600) == 0)
                return f.decide(path, Rules.caches, kind: .other)
            },
        ])
    }

    @Test func refusesGitTrackedContent() throws {
        try Self.runTable([
            GuardCase("target contains a repository", .containsGitTrackedFiles) { f in
                try f.file(f.h("Library/Caches/go-build/deep/er/.git/HEAD"))
                return f.decide(f.h("Library/Caches/go-build"), Rules.caches)
            },
            GuardCase("target contains a .git file", .containsGitTrackedFiles) { f in
                try f.file(f.h("Library/Caches/go-build/checkout/.GIT"))
                return f.decide(f.h("Library/Caches/go-build"), Rules.caches)
            },
            GuardCase("target cannot be searched", .containsGitTrackedFiles) { f in
                f.lock(try f.dir(f.h("Library/Caches/go-build/closed")))
                return f.decide(f.h("Library/Caches/go-build"), Rules.caches)
            },
            GuardCase("enclosing repository tracks files in the target", .containsGitTrackedFiles) { f in
                try f.dir(f.h("work/app/.git"))
                try f.file(f.h("work/app/package.json"))
                let path = try f.dir(f.h("work/app/node_modules"))
                return f.decide(path, Rules.artifact, with: f.makeGuard(git: FakeGit(.success(true))))
            },
            GuardCase("git check fails", .containsGitTrackedFiles) { f in
                try f.file(f.h("work/app/.git"))
                try f.file(f.h("work/app/package.json"))
                let path = try f.dir(f.h("work/app/node_modules"))
                return f.decide(path, Rules.artifact, with: f.makeGuard(git: FakeGit(.failure(TestFailure()))))
            },
            GuardCase("home is a repository that tracks the target", .containsGitTrackedFiles) { f in
                try f.dir(f.h(".git"))
                let path = try f.dir(f.h("Library/Caches/go-build"))
                return f.decide(path, Rules.caches, with: f.makeGuard(git: FakeGit(.success(true))))
            },
        ])
    }

    @Test func asksEveryEnclosingRepository() throws {
        let f = try FakeHome()
        try f.dir(f.h("work/.git"))
        try f.dir(f.h("work/app/.git"))
        try f.file(f.h("work/app/package.json"))
        let path = try f.dir(f.h("work/app/node_modules"))
        let git = FakeGit(.success(false))

        #expect(f.decide(path, Rules.artifact, with: f.makeGuard(git: git)).isAllowed)
        #expect(git.calls == [
            [f.realHome + "/work", "app/node_modules"],
            [f.realHome + "/work/app", "node_modules"],
        ])
    }

    @Test func refusesAppDataWhileTheAppRuns() throws {
        func row(_ name: String, _ relative: String, _ app: RunningApp) -> GuardCase {
            GuardCase(name, .owningAppRunning) { f in
                let rule = Rules.paths("~/Library")
                return f.decide(try f.dir(f.h(relative)), rule, with: f.makeGuard(apps: .success([nameless, app])))
            }
        }
        try Self.runTable([
            row("cache named after the bundle id", "Library/Caches/com.spotify.client", spotify),
            row("inside a cache named after the bundle id", "Library/Caches/COM.SPOTIFY.CLIENT/Data/x", spotify),
            row("saved state", "Library/Saved Application State/com.spotify.client.savedState", spotify),
            row("group container", "Library/Group Containers/group.com.spotify.client", spotify),
            row("folder named after the app", "Library/Application Support/Slack/Cache", slack),
            row("folder named after the end of the bundle id", "Library/Caches/Chrome", chrome),
            row("vendor and app folders", "Library/Application Support/Google/Chrome/Default", chrome),
            GuardCase("running applications cannot be listed", .owningAppRunning) { f in
                let path = try f.dir(f.h("Library/Caches/com.example.gone"))
                return f.decide(path, Rules.orphan, with: f.makeGuard(apps: .failure(TestFailure())))
            },
        ])
    }

    @Test func ignoresRunningAppsOutsideAppData() throws {
        let f = try FakeHome()
        let broken = f.makeGuard(apps: .failure(TestFailure()))
        #expect(f.decide(try f.dir(f.h(".npm/_cacache")), Rules.caches, with: broken).isAllowed)
        #expect(f.decide(try f.dir(f.h("Library/Fonts/Slack")), Rules.paths("~/Library/Fonts"), with: broken).isAllowed)
        #expect(AppOwnership.ownerTokens(["Library", "Caches"]).isEmpty)
        #expect(AppOwnership.ownerTokens(["Other", "Caches", "Slack"]).isEmpty)
        #expect(!AppOwnership.owns(nameless, tokens: ["", "slack"]))
    }

    // MARK: - Actions

    @Test func checksActionsAgainstTheCatalog() throws {
        let f = try FakeHome()
        let path = try f.dir(f.h("Library/Caches/go-build"))
        let target = CleanTarget.path(URL(fileURLWithPath: path), inode: f.inode(path))
        let catalog = [Rules.caches, Rules.command, Rules.orphan]
        let guardUnderTest = f.makeGuard()

        func decide(_ ruleID: String, _ method: RemovalMethod, _ target: CleanTarget, _ catalog: [Rule]?) -> GuardDecision {
            let action = CleanAction(ruleID: ruleID, method: method, target: target, estimatedBytes: 0)
            return guardUnderTest.check(action, catalog: catalog)
        }
        let prune = CleanTarget.command(["tool", "prune"])
        let webURL = try #require(URL(string: "https://example.com/Library/Caches/go-build"))
        let rows: [(String, RefusalReason?, GuardDecision)] = [
            ("path with the rule's method", nil, decide(Rules.caches.id, .delete, target, catalog)),
            ("declared command", nil, decide(Rules.command.id, .command, prune, catalog)),
            ("catalog not loaded", .catalogUnavailable, decide(Rules.caches.id, .delete, target, nil)),
            ("rule not in the catalog", .catalogUnavailable, decide("test.unknown", .delete, target, catalog)),
            ("rule id twice in the catalog", .catalogUnavailable, decide(Rules.caches.id, .delete, target, catalog + catalog)),
            ("method the rule does not declare", .outsideRuleRoot, decide(Rules.caches.id, .trash, target, catalog)),
            ("command method for a path", .outsideRuleRoot, decide(Rules.command.id, .command, target, catalog)),
            ("other arguments than declared", .outsideRuleRoot, decide(Rules.command.id, .command, .command(["tool", "prune", "-a"]), catalog)),
            ("command for a rule without one", .outsideRuleRoot, decide(Rules.caches.id, .command, prune, catalog)),
            ("command with another method", .outsideRuleRoot, decide(Rules.command.id, .delete, prune, catalog)),
            ("empty command", .outsideRuleRoot, decide(Rules.orphan.id, .command, .command([]), catalog)),
            ("fallback method outside the rule root", .outsideRuleRoot, decide(Rules.command.id, .delete, target, catalog)),
            ("target that is not a file URL", .outsideHome, decide(Rules.caches.id, .delete, .path(webURL, inode: 1), catalog)),
            ("path without a recorded inode", .identityChanged, decide(Rules.caches.id, .delete, .path(URL(fileURLWithPath: path), inode: nil), catalog)),
        ]
        for (name, expected, decision) in rows {
            #expect(decision.reason == expected, "\(name): got \(decision)")
            #expect(decision.isAllowed == (expected == nil), "\(name): got \(decision)")
        }
        #expect(decide(Rules.command.id, .command, prune, catalog) == .allowed(resolvedPath: nil))
    }

    // MARK: - Coverage of the contract

    @Test func everyRefusalReasonIsProduced() throws {
        // The tables above are grouped by reason. This keeps a new reason from going untested.
        let covered: Set<RefusalReason> = [
            .outsideHome, .outsideRuleRoot, .denylisted, .symlinkEscape, .containsGitTrackedFiles,
            .identityChanged, .owningAppRunning, .catalogUnavailable,
        ]
        #expect(covered == Set(RefusalReason.allCases))
    }

    @Test func guardSourcesNeverRemoveAnything() throws {
        let clean = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/FluffKit/Clean")
        let forbidden = ["removeItem", "trashItem", "moveItem", "replaceItem", "unlink(", "rmdir(", "rename(", "write(", "truncate(", "sh -c"]
        for name in ["Guard.swift", "GuardPath.swift", "GuardTypes.swift", "GuardWorktree.swift", "GitTrackedCheck.swift", "GitWorktrees.swift"] {
            let source = try String(contentsOf: clean.appendingPathComponent(name), encoding: .utf8)
            for call in forbidden {
                #expect(!source.contains(call), "\(name) contains \(call)")
            }
        }
    }

    @Test func checkingLeavesTheFileSystemUntouched() throws {
        let f = try FakeHome()
        try f.file(f.h("Library/Caches/go-build/ab/object"))
        try f.link(f.h("Library/Caches/go-build/inner"), to: "ab")
        let before = try FileManager.default.subpathsOfDirectory(atPath: f.base).sorted()
        #expect(f.decide(f.h("Library/Caches/go-build"), Rules.caches).isAllowed)
        #expect(f.decide(f.h("Library/Caches/go-build/inner"), Rules.caches).isAllowed)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: f.base).sorted() == before)
    }
}
