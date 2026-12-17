import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// R10: the usage capsule shows the 5-hour window with pace and reset, the week window,
/// and tokens and cost today. A part with no reading is left out.
@MainActor final class UsageCapsuleTests: XCTestCase {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    var calendar: Calendar { Self.utc }

    var options: UsageSummary.Options {
        var options = UsageSummary.Options()
        options.calendar = Self.utc
        return options
    }

    /// 2026-12-16 at hh:mm UTC.
    func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: hour, minute: minute))!
    }

    func window(_ name: String, used: Double, resets: Date, length: TimeInterval, read: Date? = nil) -> UsageWindow {
        UsageWindow(name: name, used: used, resetsAt: resets, length: length, readAt: read)
    }

    func session(_ id: String, project: String, since: Date, tokens: Int = 0, cost: Decimal? = nil, state: StatePath = "live.idle") -> Node {
        var node = Node(id: NodeID("claude-code/session/\(id)"), kind: .session, provider: ProviderID("claude-code"),
                        project: ProjectID(project), name: id, state: state, since: since)
        node.facts.tokens = tokens > 0 ? TokenCount(input: tokens / 2, output: tokens - tokens / 2) : nil
        node.facts.cost = cost
        return node
    }

    func world(_ windows: [UsageWindow], _ nodes: [Node] = []) -> World {
        var world = World(at: at(14, 30))
        world.usage = windows
        for node in nodes { world.nodes[node.id] = node }
        return world
    }

    func test_R10_gaugeShowsPercentPaceLimitAndReset() {
        let five = window("session", used: 0.62, resets: at(17, 20), length: 5 * 3_600, read: at(14, 29))

        let gauge = UsageSummary.make(world([five]), now: at(14, 30), options: options).gauge

        XCTAssertEqual(gauge?.title, "5-hour window · 62%")
        // 130 of 300 minutes gone. At 0.62 the window fills after 209.7 minutes, at 15:49.
        XCTAssertEqual(gauge?.detail, "Ahead of pace · limit near 15:49 · resets 17:20")
        XCTAssertEqual(gauge?.pace ?? 0, 130.0 / 300.0, accuracy: 0.0001)
        XCTAssertEqual(gauge?.tone, .normal)
    }

    func test_R10_gaugeTurnsAmberFromEightyAndRedAtTheLimit() {
        let tones = [0.5, 0.8, 0.96, 1.0].map { used in
            UsageSummary.make(world([window("session", used: used, resets: at(17), length: 5 * 3_600)]), now: at(14), options: options).gauge?.tone
        }

        XCTAssertEqual(tones, [.normal, .warning, .warning, .limited])
        let limited = UsageSummary.make(world([window("session", used: 1, resets: at(17), length: 5 * 3_600)]), now: at(14), options: options)
        XCTAssertEqual(limited.gauge?.detail, "Limit reached · resets 17:00")
    }

    func test_R10_weekWindowShowsAsABarWithItsPercent() {
        let week = window("week", used: 0.38, resets: at(23), length: 7 * 86_400)

        let summary = UsageSummary.make(world([week]), now: at(14), options: options)

        XCTAssertEqual(summary.week, UsageSummary.Bar(used: 0.38, title: "Week", value: "38%"))
        XCTAssertNil(summary.gauge)
    }

    func test_R10_readingOlderThanTenMinutesShowsItsAge() {
        let five = window("session", used: 0.4, resets: at(17), length: 5 * 3_600, read: at(13, 45))

        XCTAssertEqual(UsageSummary.make(world([five]), now: at(14), options: options).gauge?.title, "5-hour window · 40% · 15 min ago")
    }

    func test_R10_anOldReadingShowsItsAgeInHoursThenDays() {
        let hours = window("session", used: 0.4, resets: at(17), length: 5 * 3_600, read: at(14).addingTimeInterval(-36 * 3_600))
        let days = window("session", used: 0.4, resets: at(17), length: 5 * 3_600, read: at(14).addingTimeInterval(-3 * 86_400))

        XCTAssertEqual(UsageSummary.make(world([hours]), now: at(14), options: options).gauge?.title, "5-hour window · 40% · 36 h ago")
        XCTAssertEqual(UsageSummary.make(world([days]), now: at(14), options: options).gauge?.title, "5-hour window · 40% · 3 d ago")
    }

    func test_R10_paceSettingOffHidesThePace() {
        var world = world([window("session", used: 0.62, resets: at(17, 20), length: 5 * 3_600)])
        world.settings[UsageSummary.paceSetting] = .bool(false)

        let gauge = UsageSummary.make(world, now: at(14, 30), options: options).gauge

        XCTAssertNil(gauge?.pace)
        XCTAssertEqual(gauge?.detail, "resets 17:20")
    }

    /// Decision 9.12: with no window, the capsule shows tokens and cost alone.
    func test_R10_noWindowShowsTokensAndCostAlone() {
        let nodes = [
            session("a", project: "/Users/dev/code/lantern", since: at(9), tokens: 3_000_000, cost: Decimal(string: "6.2")),
            session("b", project: "/Users/dev/code/lantern", since: at(13), tokens: 1_100_000, cost: Decimal(string: "2.73")),
            session("c", project: "/Users/dev/code/meridian", since: at(8), state: "live.working.thinking"),
            session("old", project: "/Users/dev/code/halo", since: at(9).addingTimeInterval(-86_400), tokens: 9_000_000, cost: 40),
        ]

        let summary = UsageSummary.make(world([], nodes), now: at(14), options: options)

        XCTAssertNil(summary.gauge)
        XCTAssertNil(summary.week)
        XCTAssertEqual(summary.totals, "4.1M tokens · $8.93 today")
        XCTAssertEqual(summary.counts, "3 sessions · 2 projects")
    }

    func test_R10_capsuleLeavesOutPartsWithNoReading() {
        let nodes = [session("a", project: "/Users/dev/code/lantern", since: at(9), tokens: 1_000, cost: 1)]
        let full = world([window("session", used: 0.5, resets: at(17), length: 5 * 3_600), window("week", used: 0.2, resets: at(23), length: 7 * 86_400)], nodes)

        let wide = NSHostingView(rootView: UsageCapsule(summary: .make(full, now: at(14), options: options))).fittingSize
        let narrow = NSHostingView(rootView: UsageCapsule(summary: .make(world([], nodes), now: at(14), options: options))).fittingSize
        let empty = NSHostingView(rootView: UsageCapsule(summary: .make(world([]), now: at(14), options: options))).fittingSize

        XCTAssertGreaterThan(narrow.width, 0)
        XCTAssertGreaterThan(wide.width, narrow.width)
        XCTAssertEqual(empty.width, 0)
    }
}
