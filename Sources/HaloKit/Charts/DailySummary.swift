import Foundation

/// The daily summary notice of § Settings › Usage & Cost: the tokens and cost of the day, at the time the
/// setting "usage.dailySummary" names, such as "18:00", or never when it is "off".
/// The runtime arms the timer `core/summary` for that local time. Chart 10 posts the notice when it fires.
public enum DailySummary {
    public static let key = "usage.dailySummary"
    public static let timerName = "summary"
    public static let timer = TimerID(chart: "core", instance: Core.instance, name: timerName)
    static let day: TimeInterval = 24 * 3600

    /// The summary runs while Core is live, as every notice does.
    public static func runs(in world: World) -> Bool { Core.isLive(world) }

    /// The hour and minute of the setting. Nil when it is "off" or unreadable. Absent means 18:00.
    public static func time(_ settings: [String: SettingValue]) -> (hour: Int, minute: Int)? {
        guard case .text(let text)? = settings[key] else { return (18, 0) }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }

    /// The notice, when the setting is still on: every session that worked or changed state in the last day.
    static let post: Act = { scope, event in
        guard time(scope.world.settings) != nil else { return [] }
        let sessions = scope.world.nodes.values.filter { counts($0, at: event.at) }
        guard !sessions.isEmpty else { return [] }
        let notice = Notice(id: NoticeID("core/summary/\(Int(event.at.timeIntervalSince1970))"), kind: .usage,
                            title: "Today in Halo", body: body(sessions))
        return [.notify(notice)]
    }

    static func counts(_ node: Node, at now: Date) -> Bool {
        let isSession = node.kind == .session || node.kind == .teammate
        return isSession && node.owner == nil && now.timeIntervalSince(node.since) < day
    }

    /// "4.1M tokens · $8.93 · 3 sessions".
    static func body(_ sessions: [Node]) -> String {
        let tokens = sessions.reduce(0) { $0 + ($1.facts.tokens.map { $0.input + $0.output } ?? 0) }
        let cost = sessions.compactMap(\.facts.cost).reduce(Decimal(0), +)
        let count = sessions.count == 1 ? "1 session" : "\(sessions.count) sessions"
        return [Amounts.tokens(tokens) + " tokens", Amounts.money(cost), count].joined(separator: " · ")
    }
}

/// Short numbers for one line of text.
enum Amounts {
    /// 950, 812K, 4.1M.
    static func tokens(_ value: Int) -> String {
        switch value {
        case ..<1_000: "\(value)"
        case ..<1_000_000: "\(value / 1_000)K"
        default: String(format: "%.1fM", Double(value) / 1_000_000)
        }
    }

    static func money(_ value: Decimal) -> String {
        "$" + String(format: "%.2f", NSDecimalNumber(decimal: value).doubleValue)
    }
}
