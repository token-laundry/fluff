import Foundation
import Testing

@testable import FluffKit

@Suite struct GitTrackedCheckTests {
    /// Any executable file will do as "git" when the runner is a fake.
    private static let stand = "/bin/echo"

    @Test func asksGitWithAnArgumentArrayAndAFixedEnvironment() throws {
        let runner = FakeRunner(stdout: "node_modules/a.js\0")
        let check = GitLsFilesCheck(runner: runner, executables: ["/nonexistent/git", Self.stand])

        #expect(try check.containsTrackedFiles(repository: "/repo", relativePath: "node_modules"))
        #expect(runner.calls == [[
            Self.stand, "-c", "core.fsmonitor=false", "-C", "/repo", "ls-files", "-z", "--", "node_modules",
        ]])
        let environment = try #require(runner.commands.first?.environment)
        #expect(environment["GIT_LITERAL_PATHSPECS"] == "1")
        #expect(environment["GIT_OPTIONAL_LOCKS"] == "0")
        #expect(environment["GIT_CONFIG_NOSYSTEM"] == "1")
        #expect(environment["GIT_CONFIG_GLOBAL"] == "/dev/null")
    }

    @Test func emptyOutputMeansNothingIsTracked() throws {
        let check = GitLsFilesCheck(runner: FakeRunner(), executables: [Self.stand])
        #expect(try !check.containsTrackedFiles(repository: "/repo", relativePath: "node_modules"))
    }

    @Test func failsWhenGitIsMissingOrFails() throws {
        let missing = GitLsFilesCheck(runner: FakeRunner(), executables: ["/nonexistent/git"])
        #expect(throws: GitCheckError.gitNotFound) {
            try missing.containsTrackedFiles(repository: "/repo", relativePath: "x")
        }
        let failing = GitLsFilesCheck(runner: FakeRunner(exitCode: 128, stdout: "x"), executables: [Self.stand])
        #expect(throws: GitCheckError.gitFailed(128)) {
            try failing.containsTrackedFiles(repository: "/repo", relativePath: "x")
        }
    }

    @Test func standardLookupSkipsTheSystemShim() {
        #expect(!GitLsFilesCheck.standardExecutables.contains("/usr/bin/git"))
        #expect(GitLsFilesCheck.standardExecutables.allSatisfy { $0.hasPrefix("/") })
    }

    @Test func processRunnerPassesArgumentsWithoutAShell() throws {
        let runner = ProcessCommandRunner()
        let output = try runner.run(Command(.path("/bin/echo"), arguments: ["a b", "$HOME", ";", "*"], environment: [:]))
        #expect(output == CommandOutput(exitCode: 0, stdoutBytes: Data("a b $HOME ; *\n".utf8)))
        #expect(throws: (any Error).self) {
            try runner.run(Command(.path("/nonexistent/tool"), environment: [:]))
        }
        // A relative path is never resolved against the working directory.
        #expect(throws: CommandRunnerError.self) {
            try runner.run(Command(.path("bin/echo")))
        }
    }

    /// End to end against a real repository in a temporary directory, when git is installed.
    @Test func realGitTellsTrackedFromUntracked() throws {
        guard let git = GitLsFilesCheck.standardExecutables.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        else { return }
        let f = try FakeHome()
        let repository = try f.dir(f.h("work/app"))
        try f.file(repository + "/src/main.txt")
        try f.file(repository + "/node_modules/dep/index.txt")
        try f.file(repository + "/odd [name]*/file.txt")
        let runner = ProcessCommandRunner()
        let environment = GitLsFilesCheck.environment
        #expect(try runner.run(Command(.path(git), arguments: ["-C", repository, "init", "-q"], environment: environment)).exitCode == 0)
        #expect(try runner.run(Command(.path(git), arguments: ["-C", repository, "add", "src"], environment: environment)).exitCode == 0)

        let check = GitLsFilesCheck()
        #expect(try check.containsTrackedFiles(repository: repository, relativePath: "src"))
        #expect(try check.containsTrackedFiles(repository: repository, relativePath: "src/main.txt"))
        #expect(try !check.containsTrackedFiles(repository: repository, relativePath: "node_modules"))
        #expect(try !check.containsTrackedFiles(repository: repository, relativePath: "odd [name]*"))
        #expect(throws: GitCheckError.self) {
            try check.containsTrackedFiles(repository: f.h("work"), relativePath: "app")
        }

        // The same through the guard: the tracked directory is refused, the untracked one is not.
        let rule = Rules.paths("~/work/app/src", "~/work/app/node_modules")
        let guardUnderTest = f.makeGuard(git: check)
        #expect(f.decide(repository + "/src", rule, with: guardUnderTest).reason == .containsGitTrackedFiles)
        #expect(f.decide(repository + "/node_modules", rule, with: guardUnderTest).isAllowed)
    }
}
