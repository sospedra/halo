import Foundation
import HaloKit
import XCTest

@testable import halo

final class StatusTests: XCTestCase {
    func test_haloStatusJSONPrintsTheWorld() throws {
        let rig = try Rig()
        let world = try Fixture.world("busy")
        try rig.serve(world)

        let status = rig.run("status", "--json")

        XCTAssertEqual(status, 0)
        XCTAssertEqual(rig.captured.out.count, 1)
        let printed = try HaloJSON.decoder().decode(World.self, from: Data(rig.captured.out.joined().utf8))
        XCTAssertEqual(printed, world)
    }

    func test_haloStatusListsLiveSessionsWithStateWaitAndCost() throws {
        let rig = try Rig()
        try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("status"), 0)

        let lines = rig.captured.out
        let row = { (name: String) in lines.first { $0.hasPrefix(name + " ") } ?? "" }
        XCTAssertEqual(lines.first?.split(separator: " ", omittingEmptySubsequences: true), ["SESSION", "STATE", "WAIT", "COST"])
        XCTAssertEqual(columns(row("auth-statechart")), ["auth-statechart", "needs", "you", "2m", "00s", "$0.61"])
        XCTAssertEqual(columns(row("inbox-digest")), ["inbox-digest", "idle", "4m", "00s", "$0.22"])
        XCTAssertEqual(columns(row("pr-watch")), ["pr-watch", "sleeping", "5m", "48s", "$0.04"])
        XCTAssertTrue(row("web-perf").contains("working"))
        XCTAssertFalse(lines.contains { $0.contains("blog-draft") }, "a dormant session is not live")
        XCTAssertFalse(lines.contains { $0.contains("next dev") }, "a process is not a session")
    }

    func test_haloStatusPrintsSubagentsUnderTheirSession() throws {
        let rig = try Rig()
        let world = try Fixture.world("busy")
        try rig.serve(world)

        XCTAssertEqual(rig.run("status"), 0)

        let subagent = try XCTUnwrap(world.nodes.values.first { $0.kind == .subagent && $0.name == "lcp-audit" })
        let owner = try XCTUnwrap(subagent.owner.flatMap { world.nodes[$0] })
        let lines = rig.captured.out
        let ownerRow = try XCTUnwrap(lines.firstIndex { $0.hasPrefix(owner.name + " ") })
        let subagentRow = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("  lcp-audit ") })
        XCTAssertGreaterThan(subagentRow, ownerRow)
        XCTAssertFalse(lines[ownerRow..<subagentRow].dropFirst().contains { !$0.hasPrefix("  ") })
    }

    func test_haloStatusSaysSoWhenNoSessionIsLive() throws {
        let rig = try Rig()
        try rig.serve(try Fixture.world("empty"))

        XCTAssertEqual(rig.run("status"), 0)
        XCTAssertEqual(rig.captured.out, ["No live sessions."])
    }

    func test_haloStatusFailsWhenHaloIsNotRunning() throws {
        let rig = try Rig()

        XCTAssertEqual(rig.run("status", "--json"), 1)
        XCTAssertEqual(rig.captured.out, [])
        XCTAssertEqual(rig.captured.err, ["Halo is not running. Start it with: halo"])
    }

    private func columns(_ line: String) -> [String] {
        line.split(separator: " ").map(String.init)
    }
}
