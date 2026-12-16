import Foundation
import HaloKit
import HaloRuntime
import XCTest

/// R1: one graph holds a session with its subagent, its processes, its dev server, its connection and its artifact.
final class GraphKindsTests: ProcessFeedTestCase {
    func test_R1_everyKindOfNodeJoinsItsSession() async throws {
        let session = Processes.session
        let tracker = ScriptedTracker()
        try await start(owner: SessionOwner(pids: [100: session, 300: session]), tracker: tracker)
        let issues = ToolCall(id: ToolCallID("c1"), tool: "mcp__linear__list_issues", verb: .call, summary: "open issues", server: "linear")
        let notes = ToolCall(id: ToolCallID("c2"), tool: "Write", verb: .write, summary: "notes.md", paths: ["/Users/dev/code/lantern/notes.md"])
        await feed(Processes.agent(session, pid: 100) + Processes.agent(Processes.subagent, .subagent, owner: session) + [
            Processes.event("c1/started", about: session, .toolStarted(issues)),
            Processes.event("c1/ended", about: session, .toolEnded(issues.id, .ok("4 issues"))),
            Processes.event("c2/started", about: session, .toolStarted(notes)),
            Processes.event("c2/ended", about: session, .toolEnded(notes.id, .ok("written"))),
        ])
        tracker.send(
            Processes.new(100, parent: 50, ["claude"]),
            Processes.new(200, parent: 100, ["/bin/zsh", "-c", "eval 'swift build'"]),
            Processes.new(300, parent: 1, ["node", "/Users/dev/code/lantern/node_modules/.bin/next", "dev"]),
            Processes.change(300, .ports([3000]))
        )
        let world = await Processes.world(of: runtime) { Processes.look(Processes.node(300), in: $0) == .listening }

        let kinds = Set(world.nodes.values.map(\.kind))
        XCTAssertEqual(kinds, [.session, .subagent, .process, .connection, .artifact])
        XCTAssertEqual(Processes.look(Processes.node(200), in: world), .running)
        XCTAssertEqual(Processes.look(Processes.node(300), in: world), .listening)
        let owned = Set(world.edges.values.filter { $0.from == session && $0.kind == .owns }.map(\.to))
        let artifact = NodeID("claude-code/artifact/\(notes.paths[0])")
        XCTAssertEqual(owned, [Processes.subagent, Processes.node(200), Processes.node(300), artifact])
        let used = world.edges.values.filter { $0.from == session && $0.kind == .uses }.compactMap { world.nodes[$0.to]?.kind }
        XCTAssertEqual(used, [.connection])
    }
}
