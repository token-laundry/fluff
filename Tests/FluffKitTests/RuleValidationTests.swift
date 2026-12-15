import Foundation
import Testing

@testable import FluffKit

@Suite struct RuleValidationTests {
    @Test func validRulesHaveNoIssues() {
        #expect(RuleValidator.issues(for: RuleFixtures.pathsRule()).isEmpty)
        #expect(RuleValidator.issues(for: RuleFixtures.commandRule()).isEmpty)
        #expect(RuleValidator.issues(for: RuleFixtures.pathsRule(paths: ["~/Library/Caches/*.ShipIt"])).isEmpty)
    }

    @Test(arguments: ["go", "Go.cache", "go..cache", ".cache", "go.", "go.build cache", "go.-cache", "go_x.cache"])
    func badIdsAreRejected(id: String) {
        #expect(RuleValidator.issues(for: RuleFixtures.pathsRule(id: id)).contains(.invalidId(id)))
    }

    @Test(arguments: ["go.build-cache", "docker.build-cache", "jetbrains.cache.2024"])
    func goodIdsAreAccepted(id: String) {
        #expect(RuleValidator.isValidId(id))
    }

    @Test(arguments: ["/Library/Caches/x", "Library/Caches/x", "$HOME/Library/x", "~", "~/", "~user/x"])
    func pathsOutsideHomeAreRejected(path: String) {
        #expect(RuleValidator.issues(for: RuleFixtures.pathsRule(paths: [path])).contains(.pathNotUnderHome(path)))
    }

    @Test(arguments: ["~/Library/Caches/../../.ssh", "~/./Library", "~/Library/**/cache"])
    func unnormalizedPathsAreRejected(path: String) {
        #expect(RuleValidator.issues(for: RuleFixtures.pathsRule(paths: [path])).contains(.pathNotNormalized(path)))
    }

    @Test(arguments: [
        ("~/.ssh", "~/.ssh"),
        ("~/.ssh/known_hosts", "~/.ssh"),
        ("~/.gnupg", "~/.gnupg"),
        ("~/Library/Keychains/login.keychain-db", "~/Library/Keychains"),
        ("~/Documents/old", "~/Documents"),
        ("~/Desktop", "~/Desktop"),
        ("~/Pictures/Photos Library.photoslibrary", "~/Pictures"),
        ("~/Library/Mail", "~/Library/Mail"),
        ("~/Library/Messages/Attachments", "~/Library/Messages"),
        ("~/Library/CloudStorage/GoogleDrive", "~/Library/CloudStorage"),
        ("~/Library/Mobile Documents", "~/Library/Mobile Documents"),
        ("~/src/project/.git", ".git"),
        ("~/src/*/.git/objects", ".git"),
        ("~/Library", "~/Library/Keychains"),
        ("~/D*", "~/Documents"),
        ("~/Library/M*", "~/Library/Mail"),
        ("~/.*", ".git"),
        ("~/.s*", "~/.ssh"),
    ])
    func protectedPathsAreRejected(path: String, protected: String) {
        let issues = RuleValidator.issues(for: RuleFixtures.pathsRule(paths: [path]))
        #expect(issues.contains(.pathProtected(path: path, protected: protected)), "got \(issues)")
    }

    @Test(arguments: ["~/Library/Caches/Homebrew", "~/Library/Caches/*", "~/go/pkg/mod", "~/Library/Developer/Xcode/DerivedData"])
    func ordinaryCachePathsAreAccepted(path: String) {
        #expect(RuleValidator.pathIssues(path).isEmpty)
    }

    @Test func pathsRuleNeedsPaths() {
        var rule = RuleFixtures.pathsRule()
        rule.detect.paths = []
        #expect(RuleValidator.issues(for: rule).contains(.missingDetectField("paths")))
        rule.detect.paths = nil
        #expect(RuleValidator.issues(for: rule).contains(.missingDetectField("paths")))
    }

    @Test func emptyTextFieldsAreRejected() {
        var rule = RuleFixtures.pathsRule()
        rule.name = " "
        rule.why = ""
        rule.restore = "\n"
        let issues = RuleValidator.issues(for: rule)
        #expect(issues.contains(.emptyField("name")))
        #expect(issues.contains(.emptyField("why")))
        #expect(issues.contains(.emptyField("restore")))
    }

    @Test(arguments: ["500", "500MB", "1.5GB", "10 KiB", "2TB"])
    func goodMinSizesAreAccepted(value: String) {
        #expect(RuleValidator.issues(for: RuleFixtures.pathsRule(minSize: value)).isEmpty)
    }

    @Test(arguments: ["", "big", "500XB", "MB", "1.2.3GB"])
    func badMinSizesAreRejected(value: String) {
        #expect(RuleValidator.issues(for: RuleFixtures.pathsRule(minSize: value)).contains(.invalidMinSize(value)))
    }

    @Test func detectCommandMustBeAnArgumentArray() {
        #expect(RuleValidator.issues(for: RuleFixtures.commandRule(command: [])).contains(.emptyField("detect.command")))
        var rule = RuleFixtures.commandRule()
        rule.detect.command = nil
        #expect(RuleValidator.issues(for: rule).contains(.emptyField("detect.command")))
    }

    @Test(arguments: [
        ["docker system df"],
        ["/usr/local/bin/docker", "system", "df"],
        ["sh", "-c", "docker system df"],
        ["bash", "-c", "du -sh ~"],
        ["env", "docker"],
        ["sudo", "du"],
        ["rm", "-rf", "~/Library/Caches"],
        [""],
    ])
    func unsafeCommandsAreRejected(command: [String]) {
        let issues = RuleValidator.issues(for: RuleFixtures.commandRule(command: command))
        #expect(issues.contains { if case .invalidCommand = $0 { true } else { false } }, "got \(issues)")
    }

    @Test func removalCommandRules() {
        var rule = RuleFixtures.pathsRule()
        rule.remove = Removal(kind: .command)
        #expect(RuleValidator.issues(for: rule).contains(.removalNeedsCommand))

        rule.remove = Removal(kind: .command, command: ["sh", "-c", "rm -rf x"])
        #expect(RuleValidator.issues(for: rule).contains { if case .invalidCommand = $0 { true } else { false } })

        rule.remove = Removal(kind: .trash, command: ["go", "clean"])
        #expect(RuleValidator.issues(for: rule).contains(.removalCommandNotAllowed))

        rule.remove = Removal(kind: .command, command: ["go", "clean", "-cache"], fallback: .command)
        #expect(RuleValidator.issues(for: rule).contains(.invalidFallback))

        rule.remove = Removal(kind: .delete, fallback: .trash)
        #expect(RuleValidator.issues(for: rule).contains(.invalidFallback))

        rule.remove = Removal(kind: .command, command: ["go", "clean", "-cache"], fallback: .delete)
        #expect(RuleValidator.issues(for: rule).isEmpty)
    }

    @Test func commandDetectedRulesMustRemoveByCommand() {
        var rule = RuleFixtures.commandRule()
        rule.remove = Removal(kind: .delete)
        #expect(RuleValidator.issues(for: rule).contains(.commandRuleNeedsCommandRemoval))
    }

    @Test func artifactMarkersArePlainNamesOrSuffixes() {
        var rule = RuleFixtures.pathsRule()
        rule.detect = Detect(kind: .artifact, names: ["bin"], markers: ["package.json", ".terraform.lock.hcl", "*.csproj"])
        #expect(RuleValidator.issues(for: rule).isEmpty)
        for marker in ["", "*", "*csproj", "*.", "App.*", "*.cs*", "?.csproj", "[a]", "src/App.csproj", "*/App.csproj", "..", "**.csproj"] {
            rule.detect.markers = ["package.json", marker]
            #expect(RuleValidator.issues(for: rule) == [.invalidMarker(marker)], "\(marker)")
        }
    }

    @Test func otherKindsNeedTheirFields() {
        var rule = RuleFixtures.pathsRule()
        rule.detect = Detect(kind: .artifact)
        let artifactIssues = RuleValidator.issues(for: rule)
        #expect(artifactIssues.contains(.missingDetectField("names")))
        #expect(artifactIssues.contains(.missingDetectField("markers")))
        rule.detect = Detect(kind: .downloads)
        #expect(RuleValidator.issues(for: rule).contains(.missingDetectField("extensions")))
        rule.detect = Detect(kind: .orphan)
        #expect(RuleValidator.issues(for: rule) == [.orphanNeedsReviewAndTrash])
    }
}
