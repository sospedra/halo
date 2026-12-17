import Foundation

extension Charts {
    /// Chart 7. One instance per plan window. The instance is the window name.
    /// Every state has the same rows: a reading picks the level through the guard table, a reset clears it.
    public static let usageWindow = Chart<Scope, Event>(id: "usageWindow", initial: "unknown", states: Usage.states)
}

/// The guard table and actions of chart 7.
enum Usage {
    struct Level: Sendable {
        let state: StatePath
        let rank: Int                      // a notice fires on entry from a lower rank
        let test: @Sendable (UsageWindow, Date) -> Bool
    }

    /// The guard table, top to bottom. The first guard that passes picks the state.
    static let levels = [
        Level(state: "limited", rank: 3) { window, _ in (window.used ?? 0) >= 1 },
        Level(state: "warn95", rank: 2) { window, _ in (window.used ?? 0) >= 0.95 },
        Level(state: "warn80", rank: 1) { window, _ in (window.used ?? 0) >= 0.80 },
        Level(state: "ahead", rank: 0, test: ahead),
        Level(state: "ok", rank: 0) { _, _ in true },
    ]

    static let states: [StatePath: Row] = {
        var states = ["unknown": Row(on: rows)]
        for level in levels { states[level.state] = Row(on: rows, entry: [notify(level)]) }
        return states
    }()

    static let rows: [Trigger: [Go]] = [
        "usageWindow": levels.map { level in
            Go(to: level.state, when: { _, event in reading(event).map { level.test($0, event.at) } ?? false }, run: [store])
        },
        "timer": [Go(to: "unknown", when: { _, event in event.timerName == "reset" }, run: [clear])],
    ]

    static func reading(_ event: Event) -> UsageWindow? {
        if case .usageWindow(let window) = event.kind { window } else { nil }
    }

    /// Used is more than the elapsed share of the window plus 0.10. A window with no length is never ahead.
    static func ahead(_ window: UsageWindow, _ now: Date) -> Bool {
        guard let used = window.used, let length = window.length, length > 0, let resets = window.resetsAt else { return false }
        let elapsed = (now.timeIntervalSince(resets) + length) / length
        return used > elapsed + 0.10
    }

    static func index(_ scope: Scope) -> Int? { scope.world.usage.firstIndex { $0.name == scope.instance } }

    static func rank(_ state: StatePath) -> Int { levels.first { $0.state == state }?.rank ?? 0 }

    static func timer(_ scope: Scope) -> TimerID { timer(scope.instance) }

    static func timer(_ window: String) -> TimerID { TimerID(chart: "usageWindow", instance: window, name: "reset") }

    // MARK: Actions

    /// Store used, resetsAt and the reading time. A new reset time starts a new period. Time the reset.
    static let store: Act = { scope, event in
        guard let new = reading(event), let index = index(scope) else { return [] }
        if new.resetsAt != scope.world.usage[index].resetsAt { scope.world.usage[index].notified = [] }
        scope.world.usage[index].used = new.used
        scope.world.usage[index].resetsAt = new.resetsAt
        scope.world.usage[index].length = new.length ?? scope.world.usage[index].length
        scope.world.usage[index].readAt = new.readAt ?? event.at
        guard let resets = new.resetsAt, resets > event.at else { return [] }
        return [.startTimer(timer(scope), .span(resets.timeIntervalSince(event.at)))]
    }

    static let clear: Act = { scope, _ in
        guard let index = index(scope) else { return [] }
        scope.world.usage[index].used = nil
        scope.world.usage[index].notified = []
        return []
    }

    /// Notify once per level and period, on entry from a lower level. Each warning has its setting.
    static func notify(_ level: Level) -> Act {
        { scope, event in
            guard level.rank > 0, let index = index(scope) else { return [] }
            let window = scope.world.usage[index]
            guard rank(window.state) < level.rank, !window.notified.contains(level.state),
                  scope.isOn("usage.\(level.state)", default: true) else { return [] }
            scope.world.usage[index].notified.insert(level.state)
            let id = NoticeID("\(scope.instance)/\(level.state)")
            return [scope.notice(Notice(id: id, kind: .usage, title: "", body: body(window, level, event.at)))]
        }
    }

    /// A reading out of range, which only a wild input makes, reads as 100% and a reset now.
    static func body(_ window: UsageWindow, _ level: Level, _ now: Date) -> String {
        let used = Int(exactly: ((window.used ?? 0) * 100).rounded()) ?? 100
        guard level.rank == 3, let resets = window.resetsAt else { return "The \(window.name) window is at \(used)%" }
        let minutes = max(0, Int(exactly: (resets.timeIntervalSince(now) / 60).rounded(.towardZero)) ?? 0)
        return "The \(window.name) window is used up. It resets in \(minutes / 60) h \(minutes % 60) min"
    }
}
