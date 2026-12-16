import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

final class MappingTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_797_445_000)

    func replayBusyDay() throws -> [Event] {
        var mapper = HookMapper()
        return try Fixture.busyDay().flatMap { record in
            mapper.map(record.payload, at: record.at, route: record.viaCommand ? .command(Launch()) : .http)
        }
    }

    func test_busyDayHooksMapToLegalEvents() throws {
        let events = try replayBusyDay()
        XCTAssertEqual(Legality.problems(in: events), [])
        XCTAssertEqual(Legality.storageProblems(in: events), [])
        let sessions = Set(events.filter { $0.kind.name == "appeared" && $0.subject.raw.contains("/session/") }.map(\.subject))
        XCTAssertEqual(sessions.count, 26)
        let count = { (name: String) in events.filter { $0.kind.name == name }.count }
        XCTAssertEqual(count("blocked"), 5)
        XCTAssertEqual(count("unblocked"), 5)
        XCTAssertEqual(count("toolStarted"), 58)
        XCTAssertEqual(count("toolEnded"), 49)
        XCTAssertTrue(events.allSatisfy { $0.provider == ProviderID("claude-code") })
    }

    func test_busyDayKeepsEveryPromptAndTurn() throws {
        let events = try replayBusyDay()
        let prompts = try Fixture.busyDay().filter { String(decoding: $0.payload, as: UTF8.self).contains("\"UserPromptSubmit\"") }
        XCTAssertEqual(events.filter { $0.kind.name == "turnStarted" && $0.subject.raw.contains("/session/") }.count, prompts.count)
        let stops = events.filter { if case .turnEnded = $0.kind { return true } else { return false } }
        XCTAssertEqual(stops.count, 31 + 1 + 1)
    }

    /// The mapped busy day runs through HaloKit's reducer into one graph of sessions, subagents and files.
    func test_R1_busyDayReducesToOneGraph() throws {
        var world = World(at: .distantPast)
        for event in try replayBusyDay() { world = reduce(world, event).0 }
        let nodes = Array(world.nodes.values)
        let count = { (kind: NodeKind, state: StatePath) in nodes.filter { $0.kind == kind && $0.state == state }.count }
        XCTAssertEqual(count(.session, "dormant"), 25)
        XCTAssertEqual(count(.session, "ended"), 1)
        XCTAssertEqual(count(.subagent, "ended"), 2)
        XCTAssertEqual(nodes.filter { $0.kind == .artifact }.count, 3)
        let names = Set(nodes.filter { $0.kind == .session }.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["lantern-int", "meridian-r", "lab-bg-lantern", "lantern-a"]))
    }

    func test_toolVerbsFollowTheSecondTable() throws {
        var mapper = HookMapper()
        let names = ["Bash": ToolVerb.run, "Read": .read, "Edit": .write, "Write": .write, "NotebookEdit": .write,
                     "Grep": .search, "Glob": .search, "WebFetch": .fetch, "WebSearch": .fetch, "Agent": .spawn,
                     "SendMessage": .message, "mcp__easel__chart": .call, "TaskCreate": .other]
        for (index, (tool, verb)) in names.sorted(by: { $0.key < $1.key }).enumerated() {
            let payload = try Fixture.edited(Fixture.hook("PreToolUse"), ["tool_name": tool, "tool_use_id": "toolu_\(index)"])
            let call = mapper.map(payload, at: start, route: .http).compactMap(\.toolCall).first
            XCTAssertEqual(call?.verb, verb, tool)
            XCTAssertEqual(call?.server, tool.hasPrefix("mcp__") ? "easel" : nil, tool)
        }
    }
}

extension Event {
    var toolCall: ToolCall? {
        guard case .toolStarted(let call) = kind else { return nil }
        return call
    }
}
