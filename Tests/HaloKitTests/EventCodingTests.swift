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
