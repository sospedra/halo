import Foundation
import HaloKit

/// What the usage capsule shows, from left to right (§ Screens › Toolbar):
/// 1. A ring gauge with the percent of the 5-hour window and a pace tick.
/// 2. One line with the pace and the reset time.
/// 3. The week window as a thin bar with its percent.
/// 4. Tokens and cost today, with the count of sessions and projects.
/// A part with no reading is nil. With no known window, only the last part shows (decision 9.12).
public struct UsageSummary: Sendable, Equatable {
    /// The gauge tone: amber from 80%, red at the limit.
    public enum Tone: Sendable, Equatable { case normal, warning, limited }

    public struct Gauge: Sendable, Equatable {
        public var used: Double            // 0...1
        public var pace: Double?           // the elapsed share of the window, where the pace tick sits
        public var tone: Tone
        public var title: String           // "5-hour window · 62%"
        public var detail: String?         // "Ahead of pace · limit near 16:05 · resets 17:20"
    }

    public struct Bar: Sendable, Equatable {
        public var used: Double
        public var title: String           // "Week"
        public var value: String           // "38%"

        public init(used: Double, title: String, value: String) {
            self.used = used
            self.title = title
            self.value = value
        }
    }

    public var gauge: Gauge?
    public var week: Bar?
    public var totals: String?             // "4.1M tokens · $8.93 today"
    public var counts: String?             // "8 sessions · 3 projects"

    public var isEmpty: Bool { gauge == nil && week == nil && totals == nil && counts == nil }

    /// How the summary reads the World.
    public struct Options: Sendable {
        public var calendar = Calendar.current
        public var looks: any LookSource = ChartLooks()
        public init() {}
    }

    /// The setting "Show pace on the usage capsule". Absent means on.
    public static let paceSetting = "usage.showPace"
    /// A reading older than this shows its age.
    public static let staleAge: TimeInterval = 600

    /// True when a patch holds something the capsule reads: a plan window, a session, or the pace setting.
    public static func reads(_ patch: WorldPatch) -> Bool {
        patch.usage != nil || !patch.removedNodes.isEmpty || patch.settings[paceSetting] != nil
            || patch.nodes.contains { $0.kind == .session || $0.kind == .teammate }
    }

    public static func make(_ world: World, now: Date, options: Options = Options()) -> UsageSummary {
        let pace = world.settings[paceSetting] != .bool(false)
        let windows = UsageWindows(now: now, calendar: options.calendar, pace: pace)
        let today = TodayTotals(world, now: now, options: options)
        return UsageSummary(
            gauge: world.usage.first { $0.name == "session" }.flatMap(windows.gauge),
            week: world.usage.first { $0.name == "week" }.flatMap(windows.bar),
            totals: today.totals, counts: today.counts
        )
    }
}

// MARK: - The windows

/// The two plan windows the capsule draws. Tones follow the guard table of chart 7, read from `used`.
private struct UsageWindows {
    let now: Date
    let calendar: Calendar
    let pace: Bool

    func gauge(_ window: UsageWindow) -> UsageSummary.Gauge? {
        guard let used = window.used else { return nil }
        let title = "5-hour window · \(percent(used))" + age(window)
        return UsageSummary.Gauge(used: min(used, 1), pace: pace ? elapsed(window) : nil, tone: tone(used),
                                  title: title, detail: detail(window, used: used))
    }

    func bar(_ window: UsageWindow) -> UsageSummary.Bar? {
        guard let used = window.used else { return nil }
        return UsageSummary.Bar(used: min(used, 1), title: "Week", value: percent(used) + age(window))
    }

    func tone(_ used: Double) -> UsageSummary.Tone {
        if used >= 1 { return .limited }
        return used >= 0.8 ? .warning : .normal
    }

    func percent(_ used: Double) -> String {
        "\(Int((used * 100).rounded()))%"
    }

    /// The age of a reading older than 10 minutes: 15 min ago, then 3 h ago, then 2 d ago.
    func age(_ window: UsageWindow) -> String {
        guard let read = window.readAt, now.timeIntervalSince(read) > UsageSummary.staleAge else { return "" }
        let minutes = Int(now.timeIntervalSince(read) / 60)
        if minutes < 60 { return " · \(minutes) min ago" }
        if minutes < 48 * 60 { return " · \(minutes / 60) h ago" }
        return " · \(minutes / (24 * 60)) d ago"
    }

    /// The share of the window gone by now, from 0 to 1.
    func elapsed(_ window: UsageWindow) -> Double? {
        guard let length = window.length, length > 0, let resets = window.resetsAt else { return nil }
        return min(max(1 - resets.timeIntervalSince(now) / length, 0), 1)
    }

    /// Pace, the time the limit comes at this pace when that is before the reset, and the reset time.
    func detail(_ window: UsageWindow, used: Double) -> String? {
        let resets = window.resetsAt.map { "resets " + clock($0) }
        guard used < 1 else { return (["Limit reached"] + [resets].compactMap { $0 }).joined(separator: " · ") }
        let parts = pace ? [paceLabel(window, used: used), limit(window, used: used), resets] : [resets]
        let text = parts.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    func paceLabel(_ window: UsageWindow, used: Double) -> String? {
        guard let elapsed = elapsed(window) else { return nil }
        if used > elapsed + 0.10 { return "Ahead of pace" }
        return used < elapsed - 0.10 ? "Under pace" : "On pace"
    }

    /// At the pace so far, the moment the window reaches 100%.
    func limit(_ window: UsageWindow, used: Double) -> String? {
        guard used > 0, let length = window.length, let resets = window.resetsAt else { return nil }
        let start = resets.addingTimeInterval(-length)
        let spent = now.timeIntervalSince(start)
        guard spent > 0 else { return nil }
        let full = start.addingTimeInterval(spent / used)
        return full < resets ? "limit near " + clock(full) : nil
    }

    func clock(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

// MARK: - Today

/// Tokens and cost of the sessions active today: a session whose state began today, or that works or waits now.
/// A session's cost holds its subagents', so subagents add nothing here.
private struct TodayTotals {
    static let busy: Set<NodeLook> = [.thinking, .tool, .needsYou]

    var tokens = 0
    var cost: Decimal?
    var sessions = 0
    var projects: Set<ProjectID> = []

    init(_ world: World, now: Date, options: UsageSummary.Options) {
        let dayStart = options.calendar.startOfDay(for: now)
        for node in world.nodes.values where node.kind == .session || node.kind == .teammate {
            guard node.since >= dayStart || Self.busy.contains(options.looks.look(of: node)) else { continue }
            add(node)
        }
    }

    mutating func add(_ node: Node) {
        sessions += 1
        projects.insert(node.project)
        tokens += node.facts.tokens.map { $0.input + $0.output } ?? 0
        if let spent = node.facts.cost { cost = (cost ?? 0) + spent }
    }

    var totals: String? {
        let parts = [tokens > 0 ? Self.count(tokens) + " tokens" : nil, cost.map(Self.money)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ") + " today"
    }

    var counts: String? {
        guard sessions > 0 else { return nil }
        return Self.plural(sessions, "session") + " · " + Self.plural(projects.count, "project")
    }

    static func plural(_ count: Int, _ word: String) -> String {
        "\(count) \(word)" + (count == 1 ? "" : "s")
    }

    /// 950, 812K, 4.1M.
    static func count(_ value: Int) -> String {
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
