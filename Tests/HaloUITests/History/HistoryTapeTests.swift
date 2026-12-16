import Foundation
import HaloKit
import HaloUI
import XCTest

/// R9: the timeline reads a range of the busy day through the reducer. Lanes follow the looks the charts publish.
final class HistoryTapeTests: XCTestCase {
    static let now = HistoryWindow.at("14:50:00")

    func tape(_ range: HistoryRange = .today) throws -> HistoryTape {
        let hub = try ArchiveHub.busyDay()
        let interval = range.interval(now: Self.now, calendar: .utc)
        let input = HistoryTape.Input(
            range: range, interval: interval, start: World(at: .distantPast), events: hub.events, looks: ChartLooks(), calendar: .utc
        )
        return HistoryTape.make(input)
    }

    func lane(_ name: String, in tape: HistoryTape) throws -> Lane {
        try XCTUnwrap(tape.lanes.first { $0.name == name }, name)
    }

    func test_R9_eachSessionHasOneLaneInItsFinish() throws {
        let tape = try tape()
        let names = Set(tape.lanes.map(\.name))
        XCTAssertEqual(names, ["halo-core", "spritekit", "blog-draft", "wishlist-sync", "migrations", "web-perf", "auth-statechart", "inbox-digest", "pr-watch"])
        XCTAssertTrue(tape.lanes.allSatisfy { $0.finish != nil })
        let projects = tape.lanes.map(\.project)
        let runs = projects.indices.filter { $0 == 0 || projects[$0] != projects[$0 - 1] }
        XCTAssertEqual(runs.count, Set(projects).count, "the lanes of one project sit together")
    }

    func test_R9_segmentsFollowTheStatesTheChartsPublish() throws {
        let tape = try tape()
        let waits = try lane("auth-statechart", in: tape).segments.filter { $0.look == .needsYou }
        XCTAssertEqual(waits.first?.start, HistoryWindow.at("12:40:05"))
        XCTAssertEqual(waits.first?.end, HistoryWindow.at("12:41:14"), "the wait ends when the allowed call ends, as chart 1 says")
        XCTAssertTrue(try lane("pr-watch", in: tape).segments.contains { $0.look == .sleeping })
        XCTAssertTrue(try lane("halo-core", in: tape).segments.contains { $0.look == .working })
        XCTAssertTrue(try lane("halo-core", in: tape).segments.contains { $0.look == .idle })
        let blog = try lane("blog-draft", in: tape).segments
        XCTAssertEqual(blog.last?.end, HistoryWindow.at("10:40:00"), "a vanished session goes dormant and draws nothing")
    }

    func test_R9_messagesDrawAsArcsAndARefusedOneDrawsRed() throws {
        let tape = try tape()
        let names = Dictionary(uniqueKeysWithValues: tape.lanes.map { ($0.id, $0.name) })
        let pairs = tape.arcs.map { "\(names[$0.from] ?? "") → \(names[$0.to] ?? "")" }
        XCTAssertTrue(pairs.contains("spritekit → halo-core"))
        let refused = tape.arcs.filter(\.refused).map { "\(names[$0.from] ?? "") → \(names[$0.to] ?? "")" }
        XCTAssertEqual(refused, ["wishlist-sync → migrations"])
    }

    func test_R9_writtenFilesAndErrorsMarkTheirLanes() throws {
        let tape = try tape()
        let core = try lane("halo-core", in: tape).marks
        XCTAssertTrue(core.contains { $0.kind == .error && $0.at == HistoryWindow.at("08:58:20") })
        XCTAssertTrue(core.contains { $0.kind == .file })
        XCTAssertTrue(try lane("web-perf", in: tape).marks.contains { $0.kind == .error && $0.at == HistoryWindow.at("14:29:40") })
    }

    func test_R9_eventListFiltersAndTheCountsOfTheRange() throws {
        let tape = try tape()
        let end = Self.now
        XCTAssertEqual(tape.rows(before: end, filter: .needsYou).map(\.title), ["auth-statechart needs you", "auth-statechart needs you"])
        XCTAssertEqual(tape.rows(before: end, filter: .needsYou).last?.detail, "Bash · git push origin feat/lcp-budget")
        XCTAssertEqual(tape.rows(before: end, filter: .errors).count, 3)
        XCTAssertEqual(tape.rows(before: end, filter: .messages).first?.title, "halo-core → web-perf")
        XCTAssertTrue(tape.rows(before: end, filter: .files).allSatisfy { $0.title.hasSuffix(" written") })
        XCTAssertFalse(tape.rows(before: end, filter: .files).isEmpty)
        XCTAssertEqual(tape.rows(before: HistoryWindow.at("12:40:30"), filter: .all).first?.title, "auth-statechart needs you")
        XCTAssertEqual(tape.counts.text, "9 sessions · 13 messages · 2 waits · 3 errors")
    }

    func test_R9_theFiveHourWindowDropsAtItsReset() throws {
        let tape = try tape()
        let reset = HistoryWindow.at("12:20:00")
        XCTAssertTrue(tape.usage.window.contains { $0.at == reset && $0.used == 0 })
        XCTAssertTrue(tape.usage.resets.contains(reset))
        XCTAssertTrue(tape.usage.resets.contains(HistoryWindow.at("17:20:00")))
    }

    func test_R9_tokensAndCostPerHourCountPerSession() throws {
        let tape = try tape()
        let core = try lane("halo-core", in: tape).id
        XCTAssertTrue(tape.usage.hours.contains { ($0.tokens[core]?.output ?? 0) > 0 })
        XCTAssertTrue(tape.usage.hours.allSatisfy { Calendar.utc.component(.minute, from: $0.start) == 0 })
    }

    func test_R9_rangesDrawWholeHoursOrDays() throws {
        let today = try tape(.today)
        XCTAssertEqual(today.range.caption(today.axis, calendar: .utc), "Today, 08:00 – 15:00")
        let hour = HistoryRange.hour.interval(now: Self.now, calendar: .utc)
        XCTAssertEqual(HistoryRange.hour.caption(HistoryRange.hour.axis(hour, firstEvent: nil, calendar: .utc), calendar: .utc), "1 hour, 13:50 – 14:50")
        let week = HistoryRange.week.interval(now: Self.now, calendar: .utc)
        XCTAssertEqual(HistoryRange.week.caption(HistoryRange.week.axis(week, firstEvent: nil, calendar: .utc), calendar: .utc), "7 days, 9 Dec – 15 Dec")
        let scale = TimelineScale(axis: today.axis, width: 1_200)
        XCTAssertEqual(scale.ticks(gap: HistoryMetrics.axisLabelGap, calendar: .utc).map { HistoryClock(calendar: .utc).time($0) }.first, "08:00")
        XCTAssertEqual(scale.date(scale.x(HistoryWindow.at("12:00:00"))), HistoryWindow.at("12:00:00"))
    }
}
