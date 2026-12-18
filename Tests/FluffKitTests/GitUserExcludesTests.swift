import Foundation
import Testing

@testable import FluffKit

/// Finding the user's git ignore file without asking git.
@Suite struct GitUserExcludesTests {
    @Test func theValueIsReadFromTheCoreSection() {
        let config = """
            [user]
            \texcludesfile = /wrong/section
            [core]
            \teditor = vi
            \tExcludesFile = ~/.ignore ; mine
            [alias]
            \tst = status
            """
        #expect(GitUserExcludes.excludesFile(inConfig: config, home: "/home/u") == "/home/u/.ignore")
        #expect(GitUserExcludes.excludesFile(inConfig: "[core]\nexcludesfile=\"/a b/ignore\"", home: "/h") == "/a b/ignore")
        #expect(GitUserExcludes.excludesFile(inConfig: "[core]\nexcludesfile = /one\n[core]\nexcludesfile = /two", home: "/h") == "/two")
        #expect(GitUserExcludes.excludesFile(inConfig: "[core]\neditor = vi", home: "/h") == nil)
        #expect(GitUserExcludes.excludesFile(inConfig: "[core \"x\"]\nexcludesfile = /sub", home: "/h") == nil)
        #expect(GitUserExcludes.excludesFile(inConfig: "", home: "/h") == nil)
    }

    @Test func onlyAnExistingFileBecomesAnArgument() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fluff-excludes-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: home + "/.config/git", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }

        #expect(GitUserExcludes.arguments(home: home).isEmpty, "nothing configured, no default file")

        // The file git reads when nothing is set.
        try Data("*.log\n".utf8).write(to: URL(fileURLWithPath: home + "/.config/git/ignore"))
        #expect(GitUserExcludes.arguments(home: home) == ["-c", "core.excludesFile=\(home)/.config/git/ignore"])

        // A configured file wins, when it exists.
        try Data("[core]\nexcludesfile = ~/mine\n".utf8).write(to: URL(fileURLWithPath: home + "/.gitconfig"))
        #expect(GitUserExcludes.file(home: home) == nil, "configured but missing")
        try Data(".DS_Store\n".utf8).write(to: URL(fileURLWithPath: home + "/mine"))
        #expect(GitUserExcludes.file(home: home) == home + "/mine")

        // A relative path or a directory is not passed on.
        try Data("[core]\nexcludesfile = relative/ignore\n".utf8).write(to: URL(fileURLWithPath: home + "/.gitconfig"))
        #expect(GitUserExcludes.file(home: home) == nil)
        try Data("[core]\nexcludesfile = ~/.config\n".utf8).write(to: URL(fileURLWithPath: home + "/.gitconfig"))
        #expect(GitUserExcludes.file(home: home) == nil)
    }
}
