import Foundation

@testable import FluffKit

/// A Trash inside the fixture's temporary directory. Nothing reaches the real Trash.
final class TrashFake: TrashMoving, @unchecked Sendable {
    let directory: String
    private let lock = NSLock()
    private var recorded: [URL] = []
    private let failing: Bool

    init(directory: String, failing: Bool = false) {
        self.directory = directory
        self.failing = failing
    }

    /// Every item it was asked to move, in order.
    var calls: [URL] { lock.withLock { recorded } }

    func moveToTrash(_ item: URL) throws -> URL {
        lock.withLock { recorded.append(item) }
        if failing { throw TestFailure() }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let destination = URL(fileURLWithPath: directory + "/" + UUID().uuidString + "-" + item.lastPathComponent)
        try FileManager.default.moveItem(at: item, to: destination)
        return destination
    }
}

/// Answers free space readings from a list, repeating the last one.
final class ExecutorFakeCapacity: VolumeCapacityReading, @unchecked Sendable {
    private let lock = NSLock()
    private var readings: [Int64?]

    /// `nil` in the list is a failed reading.
    init(_ readings: [Int64?]) {
        self.readings = readings
    }

    func capacity(of volume: URL) throws -> VolumeCapacity {
        let next: Int64? = lock.withLock { readings.count > 1 ? readings.removeFirst() : readings.first ?? nil }
        guard let next else { throw TestFailure() }
        return VolumeCapacity(total: 1_000_000, available: next, availableForImportantUsage: next)
    }
}

enum ExecutorRules {
    static let delete = Rules.caches
    static let trash = Rules.make("test.trash", Detect(kind: .paths, paths: ["~/Models"]), remove: Removal(kind: .trash))
    static let prune = Rules.make(
        "test.prune",
        Detect(kind: .paths, paths: ["~/.cache/tool"]),
        remove: Removal(kind: .command, command: ["tool", "prune", "--all"], fallback: .delete)
    )
    static let all = [delete, trash, prune]
}

/// A fake home with an executor wired to fakes. Everything lives below `home.base`.
final class ExecutorFixture {
    let home: FakeHome
    let trash: TrashFake
    let log: ActionLog

    init() throws {
        home = try FakeHome()
        trash = TrashFake(directory: home.base + "/trash")
        log = ActionLog(fileURL: URL(fileURLWithPath: home.base + "/logs/actions.jsonl"))
    }

    func executor(
        inputs: @escaping ExecutorInputsLoader = { ExecutorInputs(rules: ExecutorRules.all, ignoreList: .empty) },
        log: ActionLog? = nil,
        trash: TrashFake? = nil,
        runner: any CommandRunning = FakeRunner(),
        capacity: ExecutorFakeCapacity = ExecutorFakeCapacity([100]),
        safetyGuard: FluffKit.Guard? = nil,
        gitExecutables: [String] = GitLsFilesCheck.standardExecutables
    ) -> Executor {
        Executor(
            safetyGuard: safetyGuard ?? home.makeGuard(),
            inputs: inputs,
            log: log ?? self.log,
            trash: trash ?? self.trash,
            runner: runner,
            capacity: capacity,
            commandTimeout: 30,
            gitExecutables: gitExecutables,
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )
    }

    /// An action for `path` with the inode it has right now.
    func action(_ path: String, _ rule: Rule, method: RemovalMethod? = nil, bytes: Int64 = 10) -> CleanAction {
        CleanAction(
            ruleID: rule.id,
            method: method ?? rule.remove.kind,
            target: .path(URL(fileURLWithPath: path), inode: home.inode(path)),
            estimatedBytes: bytes
        )
    }

    func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// Every path below the fake home and the outside directory, to prove nothing changed.
    func snapshot() throws -> [String] {
        try (FileManager.default.subpathsOfDirectory(atPath: home.home).map { "home/" + $0 }
            + FileManager.default.subpathsOfDirectory(atPath: home.base + "/outside").map { "outside/" + $0 }).sorted()
    }
}
