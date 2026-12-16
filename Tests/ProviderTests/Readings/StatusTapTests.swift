import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// C8: the status line payload becomes context, cost, lines and one usageWindow per window present.
final class StatusTapTests: XCTestCase {
    /// Decision 9.20: the hook server serves the tap on /t/<token>, and the payload maps to readings of its session.
    func test_C8_statusTapRouteMapsToReadings() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let payload = try Data(contentsOf: Fixture.measured.appending(path: "statusline.json"))
        XCTAssertEqual(try harness.http.send("POST", "/t/wrong", body: payload).status, 404)
        XCTAssertEqual(try harness.http.send("POST", "/t/\(harness.token)", body: payload).status, 204)
        let session = NodeID("claude-code/session/31805965-778b-41b3-bf82-ce20a43537cf")
        try await harness.waitFor("the tap readings") { $0.contains { $0.subject == session && $0.kind == .measured(.context(0.09)) } }
        let readings = harness.events.filter { $0.subject == session && $0.id.raw.hasPrefix("tap:") }.map(\.kind)
        XCTAssertEqual(readings, [.measured(.context(0.09)), .measured(.cost(Decimal(string: "0.005048")!)), .measured(.lines(LineChange(added: 0, removed: 0)))])
        await harness.stop()
    }

    static let at = Date(timeIntervalSince1970: 1_797_445_000)
    static let session = NodeID("claude-code/session/31805965-778b-41b3-bf82-ce20a43537cf")

    func payload(_ changes: [String: Any] = [:]) throws -> Data {
        let recorded = try Data(contentsOf: Fixture.measured.appending(path: "statusline.json"))
        return try Fixture.edited(recorded, changes)
    }

    func readings(_ events: [Event]) -> [Reading] {
        events.compactMap { if case .measured(let reading) = $0.kind { reading } else { nil } }
    }

    func windows(_ events: [Event]) -> [UsageWindow] {
        events.compactMap { if case .usageWindow(let window) = $0.kind { window } else { nil } }
    }

    func test_C8_statusPayloadGivesContextCostAndLines() throws {
        let events = StatusTap.events(try payload(), at: Self.at)

        XCTAssertEqual(readings(events), [
            .context(0.09), .cost(Decimal(string: "0.005048")!), .lines(LineChange(added: 0, removed: 0)),
        ])
        XCTAssertEqual(Set(events.map(\.subject)), [Self.session])
        XCTAssertEqual(Set(events.map(\.id)).count, events.count)
    }

    /// Decision 9.12: this Mac's sign-in sends no rate_limits, so no window event goes out.
    func test_C8_payloadWithoutRateLimitsSendsNoWindow() throws {
        XCTAssertEqual(windows(StatusTap.events(try payload(), at: Self.at)), [])
    }

    func test_C8_eachRateLimitWindowPresentSendsOneWindow() throws {
        let limits: [String: Any] = [
            "five_hour": ["used_percentage": 62, "resets_at": 1_797_450_000],
            "seven_day": ["used_percentage": 38.5, "resets_at": 1_797_900_000_000],
        ]
        let events = StatusTap.events(try payload(["rate_limits": limits]), at: Self.at)
        let found = windows(events)

        XCTAssertEqual(found.map(\.name), ["session", "week"])
        XCTAssertEqual(found.map(\.used), [0.62, 0.385])
        XCTAssertEqual(found.map(\.resetsAt), [Date(timeIntervalSince1970: 1_797_450_000), Date(timeIntervalSince1970: 1_797_900_000)])
        XCTAssertEqual(found.map(\.length), [5 * 3_600, 7 * 86_400])
        XCTAssertEqual(found.map(\.readAt), [Self.at, Self.at])
        XCTAssertEqual(Set(events.map(\.id)).count, events.count)
    }

    func test_C8_absentFieldsSendNoReading() throws {
        let bare = Data(#"{"session_id": "s1", "context_window": {"used_percentage": null}}"#.utf8)

        XCTAssertEqual(StatusTap.events(bare, at: Self.at), [])
        XCTAssertEqual(StatusTap.events(Data("not json".utf8), at: Self.at), [])
    }

    func test_C8_sameTapTwiceKeepsItsEventIds() throws {
        let data = try payload()

        XCTAssertEqual(StatusTap.events(data, at: Self.at).map(\.id), StatusTap.events(data, at: Self.at).map(\.id))
    }
}
