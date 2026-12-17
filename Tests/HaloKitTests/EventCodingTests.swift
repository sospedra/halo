import HaloKit
import XCTest

final class EventCodingTests: XCTestCase {
    let moment = Date(timeIntervalSinceReferenceDate: 787_502_720.25)

    func test_eventRoundTripsThroughHaloJSON() throws {
        let call = ToolCall(id: ToolCallID("toolu_1"), tool: "mcp__linear__get_issue", verb: .call, summary: "LAN-204", server: "linear")
        let event = Event(id: EventID("e1"), at: moment, provider: ProviderID("claude-code"), subject: NodeID("claude-code/session/1"), kind: .toolStarted(call))
        let data = try HaloJSON.encoder().encode(event)
        XCTAssertEqual(try HaloJSON.decoder().decode(Event.self, from: data), event)
    }

    func test_triggerIsTheEventKindCaseName() {
        let ended = Event(id: EventID("e2"), at: moment, provider: ProviderID("system"), subject: NodeID("system/process/1"), kind: .exited(status: 1))
        XCTAssertEqual(ended.trigger, "exited")
        XCTAssertEqual(EventKind.toolEnded(ToolCallID("t"), .failed("exit 1")).name, "toolEnded")
        XCTAssertNil(ended.firedTimer)
    }

    func test_worldCodesItsMapsAsJSONObjects() throws {
        var world = World(at: moment)
        let id = NodeID("claude-code/session/1")
        world.colors[id] = .sierra
        world.providers[ProviderID("claude-code")] = "hooked"
        let json = try JSONSerialization.jsonObject(with: HaloJSON.encoder().encode(world)) as? [String: Any]
        XCTAssertEqual(json?["colors"] as? [String: String], ["claude-code/session/1": "sierra"])
        XCTAssertEqual(json?["providers"] as? [String: String], ["claude-code": "hooked"])
    }

    func test_datesCodeAsISO8601WithMilliseconds() throws {
        let data = try HaloJSON.encoder().encode([moment])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"["2025-12-15T14:45:20.250Z"]"#)
        XCTAssertEqual(try HaloJSON.decoder().decode([Date].self, from: data), [moment])
    }

    func test_datesRoundTripToTheNearestMillisecond() throws {
        struct Stamp: Codable, Equatable { let at: Date }
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        for millis in stride(from: 0, to: 2_000, by: 7) {
            let exact = base.addingTimeInterval(Double(millis) / 1000)
            let data = try HaloJSON.encoder().encode(Stamp(at: exact.addingTimeInterval(0.0003)))
            let back = try HaloJSON.decoder().decode(Stamp.self, from: data)
            XCTAssertEqual(back.at.timeIntervalSince1970, exact.timeIntervalSince1970, accuracy: 0.000_001)
        }
    }

    func test_nodeDecodesFromMinimalJSON() throws {
        let json = #"{"id": "claude-code/session/1", "kind": "session", "provider": "claude-code", "facts": {}, "addedLater": 1}"#
        let node = try HaloJSON.decoder().decode(Node.self, from: Data(json.utf8))
        XCTAssertEqual(node.id, NodeID("claude-code/session/1"))
        XCTAssertEqual(node.state, "")
        XCTAssertEqual(node.since, .distantPast)
        XCTAssertEqual(node.facts, Facts())
        XCTAssertEqual(node.inFlight, [])
        XCTAssertNil(node.owner)
    }
}

extension EventCodingTests {
    /// Contract C-1 adds fields with defaults. JSON written before them still decodes.
    func test_contractAdditionsDecodeFromOlderJSON() throws {
        let decoder = HaloJSON.decoder()
        let edge = try decoder.decode(Edge.self, from: Data(#"{"from": "a", "to": "b", "kind": "talks", "volume": 2}"#.utf8))
        XCTAssertEqual(edge.beats, [])
        let patch = try decoder.decode(WorldPatch.self, from: Data(#"{"at": "2026-12-15T14:00:00.000Z"}"#.utf8))
        XCTAssertNil(patch.core)
        XCTAssertEqual(patch.sends, [])
        let world = try decoder.decode(World.self, from: Data(#"{"at": "2026-12-15T14:00:00.000Z"}"#.utf8))
        XCTAssertEqual(world.setupReasons, [:])
        let call = try decoder.decode(ToolCall.self, from: Data(#"{"id": "t", "tool": "Bash", "verb": "run", "summary": "ls", "paths": []}"#.utf8))
        XCTAssertNil(call.lines)
        let hints = try decoder.decode(NameHints.self, from: Data(#"{"title": "x"}"#.utf8))
        XCTAssertNil(hints.agent)
        XCTAssertNil(try decoder.decode(Facts.self, from: Data("{}".utf8)).terminal)
    }

    /// A terminal reading can clear the terminal. The shape stored before that change still decodes.
    func test_terminalReadingDecodesFromItsOlderShapeAndCanBeEmpty() throws {
        let stored = #"{"terminal": {"_0": {"bridge": "rex", "tty": "/dev/ttys004", "handle": "pane"}}}"#
        let reading = try HaloJSON.decoder().decode(Reading.self, from: Data(stored.utf8))
        XCTAssertEqual(reading, .terminal(TerminalRef(bridge: "rex", tty: "/dev/ttys004", handle: "pane")))
        for reading in [Reading.terminal(nil), reading] {
            let data = try HaloJSON.encoder().encode(reading)
            XCTAssertEqual(try HaloJSON.decoder().decode(Reading.self, from: data), reading)
        }
    }

    func test_patchRoundTripsWithTheNewHomes() throws {
        var patch = WorldPatch(at: moment)
        patch.core = "live"
        patch.setup = ["claude-code/hooks": "applied"]
        patch.removedSends = [EventID("i1")]
        patch.settings = ["notifications.owner": .text("halo")]
        patch.muted = [.project(ProjectID("/Users/dev/code/halo"))]
        let data = try HaloJSON.encoder().encode(patch)
        XCTAssertEqual(try HaloJSON.decoder().decode(WorldPatch.self, from: data), patch)
    }
}
