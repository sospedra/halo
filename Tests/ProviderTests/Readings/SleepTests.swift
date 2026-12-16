import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// Decision 9.8 with C9: the Stop of a turn that scheduled a run puts the session to sleep until that run.
final class SleepTests: XCTestCase {
    func test_R15_stopWithAPendingRunSleepsTheSessionUntilIt() throws {
        let stop = try Fixture.hook("Stop-with-session-crons")
        let session = "875ba632-4a03-42ee-83b0-471d6027bf58"
        let start = try Fixture.edited(try Fixture.hook("SessionStart"), ["session_id": session])
        let prompt = try Fixture.edited(try Fixture.hook("UserPromptSubmit"), ["session_id": session])
        let at = Date(timeIntervalSince1970: 1_797_445_690)
        var mapper = HookMapper()
        var events = mapper.map(start, at: at, route: .command(Launch()))
        events += mapper.map(prompt, at: at.addingTimeInterval(1))
        events += mapper.map(stop, at: at.addingTimeInterval(5))

        let world = events.reduce(World(at: at)) { reduce($0, $1).0 }

        let node = try XCTUnwrap(world.nodes[NodeID("claude-code/session/\(session)")])
        XCTAssertEqual(ChartLooks().look(of: node), .sleeping)
        XCTAssertEqual(node.facts.wake?.at, Date(timeIntervalSince1970: 1_797_445_755.751))
    }
}
