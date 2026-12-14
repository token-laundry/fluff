import Foundation

/// Says, before the confirmation sheet, why a finding cannot be cleaned right now. The guard
/// makes the real decision when a plan runs. This only reads, so the list can tell the user
/// up front instead of after a refused run.
public struct CleanUpBlockers: Sendable {
    public let home: URL
    public let planBuilder: ExecutorPlanBuilder
    public let runningApps: RunningAppsProvider
    public let fullDiskAccess: @Sendable () -> FullDiskAccessStatus

    /// Folders under `~/Library` that macOS keeps from apps without Full Disk Access.
    static let protectedAppData = ["containers", "group containers"]

    public static let needsFullDiskAccess =
        "macOS protects the data of other apps. Fluff needs Full Disk Access to clean this. After an update, remove it from that list and add it again."

    public init(
        home: URL,
        planBuilder: ExecutorPlanBuilder = ExecutorPlanBuilder(),
        runningApps: @escaping RunningAppsProvider = SystemRunningApps.provider,
        fullDiskAccess: @escaping @Sendable () -> FullDiskAccessStatus = { FullDiskAccessCheck().status() }
    ) {
        self.fullDiskAccess = fullDiskAccess
        self.home = home
        self.planBuilder = planBuilder
        self.runningApps = runningApps
    }

    /// The reason `finding` cannot be cleaned now, or nil when nothing known stands in the way.
    /// Whether no action can be planned for `finding` at all. Unlike a running app this does
    /// not pass by itself, so such a finding is not space the user can get back.
    public func cannotBePlanned(_ finding: Finding) -> Bool {
        planBuilder.plan(for: [finding]).plan.actions.isEmpty
    }

    public func reason(for finding: Finding) -> String? {
        if cannotBePlanned(finding) {
            return "The tool that cleans this was not found on this Mac."
        }
        let allProtected = !finding.items.isEmpty && finding.items.allSatisfy { item in
            let parts = relative(item.url).map { $0.lowercased() }
            return parts.count >= 3 && parts[0] == "library" && Self.protectedAppData.contains(parts[1])
        }
        if allProtected, fullDiskAccess() == .notGranted { return Self.needsFullDiskAccess }
        guard !finding.items.isEmpty, let apps = try? runningApps() else { return nil }
        var owner: RunningApp?
        for item in finding.items {
            let tokens = AppOwnership.ownerTokens(relative(item.url))
            guard !tokens.isEmpty, let app = apps.first(where: { AppOwnership.owns($0, tokens: tokens) }) else {
                // At least one item can be cleaned, so the finding stays selectable.
                return nil
            }
            owner = owner ?? app
        }
        let name = owner?.name ?? "The app that owns this"
        return "\(name) is running. Quit it to clean this."
    }

    private func relative(_ url: URL) -> [String] {
        let homeParts = home.standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > homeParts.count, Array(parts.prefix(homeParts.count)) == homeParts else { return [] }
        return Array(parts.dropFirst(homeParts.count))
    }
}
