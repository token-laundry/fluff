import Foundation
import Testing

@testable import FluffKit

/// How an installed `fluff` finds the rule catalog. Layouts are built in temporary directories.
@Suite struct CLICatalogLocationTests {
    private let bundle = RuleCatalogLocation.resourceBundleName

    private func mkdir(_ root: URL, _ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func find(executable: URL?, applications: [URL] = []) -> String? {
        RuleCatalogLocation.rulesDirectory(executable: executable, bundles: [], applicationFolders: applications)?
            .resolvingSymlinksInPath().path
    }

    private func same(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    @Test func resourceBundleNextToTheExecutable() throws {
        let root = try RuleFixtures.makeTempHome()
        let rules = try mkdir(root, "bin/\(bundle)/rules")
        #expect(find(executable: root.appendingPathComponent("bin/fluff")) == same(rules))
    }

    @Test func sharedDirectoryOfThePrefix() throws {
        let root = try RuleFixtures.makeTempHome()
        _ = try mkdir(root, "bin")
        let rules = try mkdir(root, "share/fluff/rules")
        #expect(find(executable: root.appendingPathComponent("bin/fluff")) == same(rules))
    }

    @Test func aSymlinkedExecutableIsResolvedFirst() throws {
        let root = try RuleFixtures.makeTempHome()
        let bin = try mkdir(root, "cellar/1.0/bin")
        let rules = try mkdir(root, "cellar/1.0/share/fluff/rules")
        let real = bin.appendingPathComponent("fluff")
        try Data().write(to: real)
        let links = try mkdir(root, "links")
        let link = links.appendingPathComponent("fluff")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(find(executable: link) == same(rules))
    }

    @Test func executableInsideAnAppBundle() throws {
        let root = try RuleFixtures.makeTempHome()
        _ = try mkdir(root, "Some.app/Contents/MacOS")
        let rules = try mkdir(root, "Some.app/Contents/Resources/\(bundle)/Contents/Resources/rules")
        #expect(find(executable: root.appendingPathComponent("Some.app/Contents/MacOS/fluff")) == same(rules))
    }

    @Test func installedAppIsTheLastResort() throws {
        let root = try RuleFixtures.makeTempHome()
        _ = try mkdir(root, "bin")
        let applications = try mkdir(root, "Applications")
        let inApp = try mkdir(root, "Applications/Fluff.app/Contents/Resources/\(bundle)/Contents/Resources/rules")
        let executable = root.appendingPathComponent("bin/fluff")
        #expect(find(executable: executable, applications: [applications]) == same(inApp))

        let ownRules = try mkdir(root, "share/fluff/rules")
        #expect(find(executable: executable, applications: [applications]) == same(ownRules), "its own files win over the app's")
    }

    @Test func loadedBundlesAreSearchedInAndNextToThem() throws {
        let root = try RuleFixtures.makeTempHome()
        let rules = try mkdir(root, "products/\(bundle)/rules")
        let found = RuleCatalogLocation.candidates(
            executable: nil, bundleLocations: [root.appendingPathComponent("products")], applicationFolders: [])
        #expect(found.map(\.path).contains(rules.path))
    }

    @Test func nothingFoundIsNilAndNotACrash() throws {
        let root = try RuleFixtures.makeTempHome()
        #expect(find(executable: root.appendingPathComponent("bin/fluff"), applications: [root]) == nil)
        #expect(find(executable: nil) == nil)
    }

    @Test func aFileNamedRulesDoesNotCount() throws {
        let root = try RuleFixtures.makeTempHome()
        let share = try mkdir(root, "share/fluff")
        try Data().write(to: share.appendingPathComponent("rules"))
        #expect(find(executable: root.appendingPathComponent("bin/fluff")) == nil)
    }
}
