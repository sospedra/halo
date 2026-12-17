import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

final class SessionTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_797_445_000)
    static let lantern = "34ad9b6b-5874-4e57-9661-f3773dbdfe8e"
    static let meridian = "31805965-0000-4000-8000-000000000001"

    func node(_ session: String) -> NodeID { NodeID("claude-code/session/\(session)") }

    func test_C2_eachSessionStartSourceMapsToItsAction() throws {
        var mapper = HookMapper()
        let at = { (seconds: Double) in self.start.addingTimeInterval(seconds) }
        let lantern = node(Self.lantern)
        let started = mapper.map(try Fixture.hook("SessionStart"), at: at(0), route: .command(Launch(pid: 94488)))
        let path = "/Users/dev/.claude/projects/-Users-dev-code-lantern/\(Self.lantern).jsonl"
        XCTAssertEqual(started.map(\.kind.name), ["appeared", "measured", "measured"])
        XCTAssertEqual(started.dropFirst().map(\.kind), [.measured(.transcript(path)), .measured(.pid(94488))])
        XCTAssertEqual(started.first?.subject, lantern)
        XCTAssertEqual(mapper.map(try Fixture.hook("SessionEnd"), at: at(1)).map(\.kind), [.vanished])
        let resumed = mapper.map(try Fixture.hook("SessionStart-resume"), at: at(2), route: .command(Launch()))
        XCTAssertEqual(resumed.map(\.kind.name), ["appeared"])
        XCTAssertEqual(resumed.first?.subject, lantern)
        let compacted = mapper.map(try Fixture.hook("SessionStart-compact"), at: at(3), route: .command(Launch()))
        XCTAssertEqual(compacted.map(\.kind), [.measured(.compacting(false))])
        _ = mapper.map(try Fixture.hook("UserPromptSubmit"), at: at(4))
        let cleared = mapper.map(try Fixture.hook("SessionEnd-clear"), at: at(5))
        XCTAssertEqual(cleared.map(\.kind), [.ended])
        let next = mapper.map(try Fixture.hook("SessionStart-clear"), at: at(6), route: .command(Launch()))
        let successor = node("22d0424f-9694-4e7b-939d-9bf57e73cec9")
        XCTAssertEqual(next.map(\.kind.name), ["appeared", "measured", "linked"])
        XCTAssertEqual(next.last?.subject, node("10c8dd41-457f-4b53-a2e2-807b5836ef4d"))
        XCTAssertEqual(next.last?.kind, .linked(to: successor, .becomes, note: "cleared"))
    }

    /// Fact 10: a fork's transcript starts with every message UUID of its source.
    func test_C2_forkLinksToTheSessionItCopies() async throws {
        let fork = "7ec862f8-0da3-43b2-a350-4c136f0bfb66"
        let source = "03df745b-d57f-4920-9ee7-bc152e9ff230"
        let copy = try Fixture.transcript("fork-ai-title.jsonl")
        let lines = copy.split(separator: 0x0A)
        let harness = try ProviderHarness { _ in }
        let origin = Data(lines.prefix(30).joined(separator: [0x0A])) + Data([0x0A])
        try ProviderHarness.write(origin, to: harness.transcript(source))
        try ProviderHarness.write(copy, to: harness.transcript(fork))
        try await harness.start()
        let payload = try Fixture.hook("SessionStart-fork").edited(["transcript_path": harness.transcript(fork).path])
        _ = try harness.http.send("POST", "/s/\(harness.token)", body: payload)
        try await harness.waitFor("the fork link") { $0.contains { $0.kind.name == "linked" } }
        let link = harness.events.first { $0.kind.name == "linked" }
        XCTAssertEqual(link?.subject, node(source))
        XCTAssertEqual(link?.kind, .linked(to: node(fork), .becomes, note: "fork"))
        await harness.stop()
    }

    func test_C2_processWithTheInboxSocketBelongsToItsSession() async throws {
        // A live process stands in for claude: a PID that is gone ends the session and its open calls.
        let claude = try OwnershipTests.liveProcess()
        defer { claude.terminate() }
        let pid = claude.processIdentifier
        let harness = try ProviderHarness()
        try await harness.start()
        let socket = "/tmp/cc-socks/\(pid).sock"
        _ = try harness.http.send("POST", "/s/\(harness.token)?pid=\(pid)&sock=\(socket)&tok=T", body: Fixture.hook("SessionStart"))
        _ = try harness.post(Fixture.hook("PreToolUse-subagent-Bash"))
        try await harness.waitFor("the subagent call") { $0.contains { $0.kind.name == "toolStarted" } }
        var server = ProcessSighting(pid: 5001, command: "node", change: .new)
        server.environment = ["CLAUDE_CODE_MESSAGING_SOCKET": socket]
        server.arguments = ["node", "server.js"]
        XCTAssertEqual(harness.provider.owner(of: server), node(Self.lantern))
        var shell = server
        shell.arguments = ["/bin/zsh", "-c", "source ~/.zshrc; eval 'echo from-subagent'"]
        // The provider records the subagent's open Bash call just after it emits toolStarted, so poll for it.
        let subagent = NodeID("claude-code/subagent/a19836570621268e9")
        try await harness.waitFor("the subagent claim") { _ in harness.provider.owner(of: shell) == subagent }
        XCTAssertEqual(harness.provider.owner(of: shell), subagent)
        XCTAssertNil(harness.provider.owner(of: ProcessSighting(pid: 5002, command: "zsh", change: .new)))
        await harness.stop()
    }

    func test_R11_socketFileAnnouncesASessionWithoutHooks() async throws {
        let pid = getpid()
        let harness = try ProviderHarness()
        try await harness.start()
        let record = ["pid": Int(pid), "sessionId": Self.meridian, "name": "meridian-r", "cwd": "/Users/dev/code/meridian", "kind": "interactive"] as [String: Any]
        try ProviderHarness.write(JSONSerialization.data(withJSONObject: record), to: harness.paths.sessionsFolder.appending(path: "\(pid).json"))
        let socket = harness.paths.socketFolders[0].appending(path: "\(pid).sock")
        try ProviderHarness.write(Data(), to: socket)
        try await harness.waitFor("appeared") { $0.contains { $0.kind.name == "appeared" } }
        let appeared = harness.events.first { $0.kind.name == "appeared" }
        XCTAssertEqual(appeared?.subject, node(Self.meridian))
        guard case .appeared(let seed)? = appeared?.kind else { return XCTFail("no seed") }
        XCTAssertEqual(seed.project, ProjectID("/Users/dev/code/meridian"))
        XCTAssertEqual(seed.hints.agent, "meridian-r")
        XCTAssertTrue(harness.events.contains { $0.kind == .measured(.pid(pid)) })
        var process = ProcessSighting(pid: 7001, command: "npm", change: .new)
        process.environment = ["CLAUDE_CODE_MESSAGING_SOCKET": socket.path]
        XCTAssertEqual(harness.provider.owner(of: process), node(Self.meridian))
        try FileManager.default.removeItem(at: socket)
        try await harness.waitFor("vanished") { $0.contains { $0.kind == .vanished } }
        await harness.stop()
    }

    func test_R11_growingTranscriptAnnouncesASessionWithoutHooks() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        try ProviderHarness.write(Fixture.transcript("peer-message.jsonl"), to: harness.transcript(Self.meridian))
        try await harness.waitFor("tokens") { $0.contains { $0.kind.name == "measured" } }
        let events = harness.events.filter { $0.subject == node(Self.meridian) }
        XCTAssertEqual(events.first?.kind.name, "appeared")
        XCTAssertFalse(events.contains { $0.kind == .vanished })
        XCTAssertTrue(events.contains { $0.kind == .measured(.model("claude-haiku-5-5")) })
        XCTAssertEqual(Legality.problems(in: harness.events), [])
        await harness.stop()
    }

    /// Booting, catching up: a session that only its transcript knows is history, so it shows dormant.
    func test_R11_firstScanShowsEarlierSessionsAsDormantBeforeCaughtUp() async throws {
        let harness = try ProviderHarness { paths in
            let file = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern/\(Self.lantern).jsonl")
            try ProviderHarness.write(Fixture.transcript("subagents.jsonl"), to: file)
        }
        try await harness.start()
        let names = harness.events.filter { $0.subject == node(Self.lantern) }.map(\.kind.name)
        XCTAssertEqual(names.first, "appeared")
        XCTAssertEqual(names.last, "vanished")
        let caughtUp = harness.events.firstIndex { $0.kind == .lifecycle(.caughtUp) }
        let vanished = harness.events.firstIndex { $0.kind == .vanished }
        XCTAssertLessThan(try XCTUnwrap(vanished), try XCTUnwrap(caughtUp))
        XCTAssertEqual(harness.events.last { $0.kind == .lifecycle(.caughtUp) }?.provider, ProviderID("claude-code"))
        await harness.stop()
    }

    func test_R11_rosterAnnouncesBackgroundSessions() async throws {
        let roster = """
        [{"pid":5866,"id":"03df745b","cwd":"/Users/dev/code/lantern","kind":"background","sessionId":"03df745b-d57f-4920-9ee7-bc152e9ff230","name":"lab-bg-lantern","status":"idle","state":"done"},
         {"pid":5870,"id":"aa11bb22","cwd":"/Users/dev/code/meridian","kind":"background","sessionId":"aa11bb22-0000-4000-8000-000000000002","name":"nightly","status":"failed","state":"failed"},
         {"pid":99933,"kind":"interactive","sessionId":"3400e8c9-69cb-4d2a-92d9-a4fda9c4d8fc","name":"lantern-int","status":"idle"}]
        """
        var setup = ProviderHarness.Setup()
        setup.binary = true
        setup.roster = { _ in Data(roster.utf8) }
        let harness = try ProviderHarness(setup)
        try await harness.start()
        let background = harness.events.filter { $0.subject == node("03df745b-d57f-4920-9ee7-bc152e9ff230") }
        XCTAssertEqual(background.map(\.kind), [background.first?.kind, .measured(.pid(5866))])
        guard case .appeared(let seed)? = background.first?.kind else { return XCTFail("no seed") }
        XCTAssertEqual(seed.hints.agent, "lab-bg-lantern")
        let failed = harness.events.filter { $0.subject == node("aa11bb22-0000-4000-8000-000000000002") }
        XCTAssertEqual(failed.map(\.kind.name), ["appeared", "measured", "vanished"])
        XCTAssertFalse(harness.events.contains { $0.subject == node("3400e8c9-69cb-4d2a-92d9-a4fda9c4d8fc") })
        await harness.stop()
    }

    func test_R1_mappingShowsSubagentsTeammatesConnectionsAndFiles() throws {
        var mapper = HookMapper()
        let events = try Fixture.busyDay().flatMap { mapper.map($0.payload, at: $0.at, route: $0.viaCommand ? .command(Launch()) : .http) }
        let subagents = events.compactMap { event -> NodeSeed? in
            guard case .appeared(let seed) = event.kind, seed.kind == .subagent else { return nil }
            return seed
        }
        XCTAssertEqual(subagents.count, 2)
        XCTAssertTrue(subagents.allSatisfy { $0.owner?.raw.hasPrefix("claude-code/session/") == true })
        let writes = events.compactMap(\.toolCall).filter { $0.verb == .write }
        XCTAssertTrue(writes.allSatisfy { $0.paths.count == 1 })
        let byAgent = events.compactMap(\.toolCall).filter { $0.by != nil }
        XCTAssertEqual(Set(byAgent.compactMap(\.by)).count, 2)
        let call = try Fixture.edited(Fixture.hook("PreToolUse"), ["tool_name": "mcp__easel__chart", "tool_use_id": "toolu_mcp"])
        XCTAssertEqual(mapper.map(call, at: start).compactMap(\.toolCall).first?.server, "easel")
        let idle = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "TeammateIdle", "session_id": Self.lantern, "teammate_name": "reviewer", "cwd": "/Users/dev/code/lantern",
        ])
        let teammate = mapper.map(idle, at: start)
        XCTAssertEqual(teammate.map(\.kind.name), ["appeared", "turnEnded"])
        XCTAssertEqual(teammate.first?.subject, NodeID("claude-code/teammate/reviewer"))
        guard case .appeared(let seed)? = teammate.first?.kind else { return XCTFail("no seed") }
        XCTAssertEqual(seed.kind, .teammate)
        XCTAssertEqual(seed.owner, node(Self.lantern))
    }

    /// Contract C-1: Edit, Write and NotebookEdit calls carry the lines their input adds and removes.
    func test_R1_writeCallsCarryTheirLines() throws {
        var mapper = HookMapper()
        let calls: [(String, [String: Any], LineChange?)] = [
            ("Write", ["file_path": "/Users/dev/code/lantern/notes.md", "content": "one\ntwo\nthree\n"], LineChange(added: 3, removed: 0)),
            ("Edit", ["file_path": "/Users/dev/code/lantern/notes.md", "old_string": "two", "new_string": "2\n2"], LineChange(added: 2, removed: 1)),
            ("NotebookEdit", ["notebook_path": "/Users/dev/code/lantern/a.ipynb", "new_source": "x = 1"], LineChange(added: 1, removed: 0)),
            ("Read", ["file_path": "/Users/dev/code/lantern/notes.md"], nil),
        ]
        for (index, (tool, input, lines)) in calls.enumerated() {
            let payload = try Fixture.hook("PreToolUse").edited(["tool_name": tool, "tool_input": input, "tool_use_id": "toolu_\(index)"])
            let call = mapper.map(payload, at: start).compactMap(\.toolCall).first
            XCTAssertEqual(call?.lines, lines, tool)
            XCTAssertEqual(call?.paths.count, 1, tool)
        }
    }
}
