import Foundation

/// Something worth telling the user about while the app is in the background.
/// Section 10 of docs/design.md, Notifications: only these three kinds exist.
public enum DiskNotification: Sendable, Equatable {
    /// The disk state got worse and is now Tight or Critical.
    case stateChanged(to: HealthState, free: Int64)
    /// One rule or folder grew by more than the threshold within the growth period.
    case growth(id: String, name: String, grownBytes: Int64)
    /// At the pace of the last weeks the disk is full within `days` days.
    case fillingUp(days: Int, free: Int64)

    /// Stable per kind and subject, so a newer notification replaces the older one.
    public var identifier: String {
        switch self {
        case .stateChanged: "fluff.state"
        case .growth(let id, _, _): "fluff.growth.\(id)"
        case .fillingUp: "fluff.forecast"
        }
    }

    public var title: String {
        switch self {
        case .stateChanged(let state, _):
            state == .critical ? "Disk space is critical" : "Disk space is getting tight"
        case .growth(_, let name, let grownBytes):
            "\(name) grew by \(ByteFormat.string(grownBytes))"
        case .fillingUp(let days, _):
            days <= 1 ? "Disk full in about a day" : "Disk full in about \(days) days"
        }
    }

    public var body: String {
        switch self {
        case .stateChanged(let state, let free):
            let freeText = "\(ByteFormat.string(free)) free on the startup disk."
            return state == .critical
                ? "\(freeText) macOS updates and snapshots can start failing. Open Fluff to see what can go."
                : "\(freeText) Open Fluff to see what can go."
        case .growth:
            return "In the last \(TopGrowers.period) days. Open Fluff to take a look."
        case .fillingUp(_, let free):
            return "\(ByteFormat.string(free)) free, and it is going down at a steady pace. Open Fluff to see what can go."
        }
    }
}

/// What the notification policy remembers between checks, so nothing is announced twice.
public struct NotificationMemory: Sendable, Codable, Equatable {
    /// The state seen at the last check. Nil before the first check.
    public var lastState: HealthState?
    /// The state of the last state notification and the day number it was sent on.
    public var stateNotified: HealthState?
    public var stateNotifiedDay: Int?
    /// Day number of the last growth notification per rule id or folder path.
    public var growthNotifiedDay: [String: Int]
    /// Day number of the last forecast notification.
    public var forecastNotifiedDay: Int?

    public init(
        lastState: HealthState? = nil,
        stateNotified: HealthState? = nil,
        stateNotifiedDay: Int? = nil,
        growthNotifiedDay: [String: Int] = [:],
        forecastNotifiedDay: Int? = nil
    ) {
        self.lastState = lastState
        self.stateNotified = stateNotified
        self.stateNotifiedDay = stateNotifiedDay
        self.growthNotifiedDay = growthNotifiedDay
        self.forecastNotifiedDay = forecastNotifiedDay
    }

    private enum CodingKeys: String, CodingKey {
        case lastState, stateNotified, stateNotifiedDay, growthNotifiedDay, forecastNotifiedDay
    }

    /// Missing or unknown values fall back to an empty memory.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastState = (try? container.decodeIfPresent(HealthState.self, forKey: .lastState)) ?? nil
        stateNotified = (try? container.decodeIfPresent(HealthState.self, forKey: .stateNotified)) ?? nil
        stateNotifiedDay = (try? container.decodeIfPresent(Int.self, forKey: .stateNotifiedDay)) ?? nil
        growthNotifiedDay =
            (try? container.decodeIfPresent([String: Int].self, forKey: .growthNotifiedDay)) ?? [:]
        forecastNotifiedDay = (try? container.decodeIfPresent(Int.self, forKey: .forecastNotifiedDay)) ?? nil
    }
}

/// The result of one policy check: what to post now and what to remember for the next check.
public struct NotificationDecision: Sendable, Equatable {
    public let notifications: [DiskNotification]
    public let memory: NotificationMemory

    public init(notifications: [DiskNotification], memory: NotificationMemory) {
        self.notifications = notifications
        self.memory = memory
    }
}

/// Decides when the user is notified. Pure: the same input always gives the same decision.
public enum NotificationPolicy {
    /// Growth of one rule or folder has to exceed this to be announced. 10 GB, decimal as in `ByteFormat`.
    public static let growthThresholdBytes: Int64 = 10_000_000_000
    /// Days before the same rule or folder is announced again. Matches the growth period.
    public static let growthQuietDays = TopGrowers.period
    /// Days before a change to the same state is announced again, so free space that hovers
    /// around a threshold does not notify on every crossing.
    public static let stateQuietDays = 1
    /// A forecast of this many days or fewer until the disk is full is announced.
    public static let forecastWarningDays = 14
    /// Days before the forecast is announced again.
    public static let forecastQuietDays = 7

    /// - Parameters:
    ///   - enabled: the "Show notifications" setting. Off means nothing is posted, ever.
    ///   - state: the current disk state.
    ///   - free: free bytes right now, for the notification text.
    ///   - growers: growth over the last `TopGrowers.period` days, as in `HealthReport.topGrowers`.
    ///   - forecastDays: days until the disk is full at the current pace, as in
    ///     `HealthReport.forecastDays`. Nil when there is no forecast.
    ///   - today: days since 1970-01-01 for the local day, see `HistoryDay`.
    ///   - memory: what the previous check returned.
    ///
    /// State: a notification is posted only when the state got worse since the previous check
    /// (Healthy to Tight, Healthy or Tight to Critical). The first check only records the state,
    /// and a recovery (Critical to Tight, anything to Healthy) is silent. The state is recorded
    /// even while notifications are off, so switching them on does not announce an old change.
    ///
    /// Growth: each grower above `growthThresholdBytes` is announced once per `growthQuietDays`.
    ///
    /// Forecast: announced when the disk is full within `forecastWarningDays`, once per
    /// `forecastQuietDays`. Silent while the state is Critical, which has its own notification,
    /// and in a check that already announces a state change.
    public static func decide(
        enabled: Bool,
        state: HealthState,
        free: Int64,
        growers: [Grower],
        forecastDays: Int? = nil,
        today: Int,
        memory: NotificationMemory
    ) -> NotificationDecision {
        var memory = memory
        var notifications: [DiskNotification] = []

        let previous = memory.lastState
        memory.lastState = state
        if enabled, let previous, severity(state) > severity(previous),
            !isQuiet(since: memory.stateNotified == state ? memory.stateNotifiedDay : nil, today: today, days: stateQuietDays)
        {
            notifications.append(.stateChanged(to: state, free: free))
            memory.stateNotified = state
            memory.stateNotifiedDay = today
        }

        memory.growthNotifiedDay = memory.growthNotifiedDay.filter {
            isQuiet(since: $0.value, today: today, days: growthQuietDays)
        }
        if enabled {
            for grower in growers
            where grower.grownBytes > growthThresholdBytes && memory.growthNotifiedDay[grower.id] == nil {
                notifications.append(.growth(id: grower.id, name: grower.name, grownBytes: grower.grownBytes))
                memory.growthNotifiedDay[grower.id] = today
            }
        }
        if enabled, let forecastDays, forecastDays <= forecastWarningDays, state != .critical,
            !notifications.contains(where: { if case .stateChanged = $0 { true } else { false } }),
            !isQuiet(since: memory.forecastNotifiedDay, today: today, days: forecastQuietDays)
        {
            notifications.append(.fillingUp(days: max(0, forecastDays), free: free))
            memory.forecastNotifiedDay = today
        }
        return NotificationDecision(notifications: notifications, memory: memory)
    }

    /// Whether a notification sent on `day` still silences a new one today.
    /// A day in the future (the clock was set back) does not.
    private static func isQuiet(since day: Int?, today: Int, days: Int) -> Bool {
        guard let day else { return false }
        return day <= today && today - day < days
    }

    private static func severity(_ state: HealthState) -> Int {
        switch state {
        case .healthy: 0
        case .tight: 1
        case .critical: 2
        }
    }
}
