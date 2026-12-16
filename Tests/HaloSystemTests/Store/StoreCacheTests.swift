import Foundation
import HaloKit
import HaloSystem
import XCTest

final class StoreCacheTests: StoreTestCase {
    private let hour: TimeInterval = 3600

    func test_pruneDropsEventsOlderThanTheCutoff() async throws {
        let store = try openStore()
        try await store.append([event("old", at: minutes(1)), event("new", at: minutes(10))])

        try await store.prune(olderThan: minutes(5))
        let kept = try await store.events(after: nil, limit: 10)
        XCTAssertEqual(ids(kept), ["new"])
    }

    func test_pruneKeepsOneSnapshotPerHourBeyondTheLastDay() async throws {
        let store = try openStore()
        let newest = day0.addingTimeInterval(3 * 24 * hour)
        let oldHour = day0.addingTimeInterval(10 * hour)
        for offset in [0.0, 300, 600] {
            try await store.saveSnapshot(world(at: oldHour.addingTimeInterval(offset), named: "old \(offset)"))
        }
        for offset in [-600.0, -300, 0] {
            try await store.saveSnapshot(world(at: newest.addingTimeInterval(offset), named: "recent \(offset)"))
        }

        try await store.prune(olderThan: day0)
        let inOldHour = try await store.snapshot(before: oldHour.addingTimeInterval(299))
        XCTAssertNil(inOldHour, "the earlier snapshots of a thinned hour are gone")
        let lastOfOldHour = try await store.snapshot(before: oldHour.addingTimeInterval(hour - 1))
        XCTAssertEqual(lastOfOldHour, world(at: oldHour.addingTimeInterval(600), named: "old 600.0"))
        let recent = try await store.snapshot(before: newest.addingTimeInterval(-301))
        XCTAssertEqual(recent, world(at: newest.addingTimeInterval(-600), named: "recent -600.0"))
    }

    func test_pruneDropsSnapshotsOlderThanTheCutoff() async throws {
        let store = try openStore()
        try await store.saveSnapshot(world(at: minutes(1)))
        try await store.saveSnapshot(world(at: minutes(10)))

        try await store.prune(olderThan: minutes(5))
        let before = try await store.snapshot(before: minutes(9))
        XCTAssertNil(before)
    }

    func test_snapshotProjectsNodesAndEdges() async throws {
        let store = try openStore()
        var snapshot = World(at: minutes(30))
        let node = session("claude-code/session/a", since: minutes(10))
        snapshot.nodes[node.id] = node
        let edge = Edge(from: node.id, to: NodeID("claude-code/session/b"), kind: .talks, last: minutes(20))
        snapshot.edges[edge.id] = edge
        try await store.saveSnapshot(snapshot)

        let nodes = try await store.nodes()
        let edges = try await store.edges()
        XCTAssertEqual(nodes, [node])
        XCTAssertEqual(edges, [edge])
    }

    func test_projectedNodesAndEdgesOutliveTheirSnapshotUntilTheyAgePast30Days() async throws {
        let store = try openStore()
        var first = World(at: minutes(30))
        let ended = session("claude-code/session/old", since: minutes(10))
        first.nodes[ended.id] = ended
        try await store.saveSnapshot(first)
        var second = World(at: minutes(60))
        let live = session("claude-code/session/new", since: minutes(50))
        second.nodes[live.id] = live
        try await store.saveSnapshot(second)

        let both = try await store.nodes()
        XCTAssertEqual(both.map(\.id.raw), ["claude-code/session/new", "claude-code/session/old"])
        try await store.prune(olderThan: minutes(20))
        let kept = try await store.nodes()
        XCTAssertEqual(kept.map(\.id.raw), ["claude-code/session/new"])
    }

    func test_snapshotKeepsTheNewestUsageReadingOfEachHour() async throws {
        let store = try openStore()
        var node = session("claude-code/session/a", since: minutes(0))
        try await store.saveSnapshot(worldHolding(node, at: minutes(10)))
        node.facts.tokens = TokenCount(input: 2_000, output: 500)
        node.facts.cost = Decimal(string: "0.90")
        try await store.saveSnapshot(worldHolding(node, at: minutes(50)))
        try await store.saveSnapshot(worldHolding(node, at: minutes(70)))

        let usage = try await store.usage(in: DateInterval(start: day0, end: minutes(120)))
        XCTAssertEqual(usage.map(\.hour), [day0, minutes(60)])
        XCTAssertEqual(usage.first?.tokens, TokenCount(input: 2_000, output: 500))
        XCTAssertEqual(usage.first?.cost, Decimal(string: "0.90"))
        XCTAssertEqual(usage.first?.model, "claude-opus-4-5")
    }

    func test_snapshotProjectsTheSettingsOfTheWorld() async throws {
        let store = try openStore()
        var snapshot = World(at: minutes(1))
        snapshot.settings = ["notifications.owner": .text("halo"), "appearance.glow": .number(0.45)]
        try await store.saveSnapshot(snapshot)

        let settings = try await store.settings()
        XCTAssertEqual(settings, snapshot.settings)
    }

    func test_offsetIsKeptWhileItsFileExists() async throws {
        let store = try openStore()
        let transcript = folder.appending(path: "session.jsonl")
        FileManager.default.createFile(atPath: transcript.path, contents: Data("{}\n".utf8))
        let offset = FileOffset(path: transcript.path, inode: 42, position: 3)
        try await store.saveOffset(offset)

        try await store.prune(olderThan: day0)
        let kept = try await store.offset(of: transcript.path)
        XCTAssertEqual(kept, offset)
        try FileManager.default.removeItem(at: transcript)
        try await store.prune(olderThan: day0)
        let gone = try await store.offset(of: transcript.path)
        XCTAssertNil(gone)
    }

    private func worldHolding(_ node: Node, at moment: Date) -> World {
        var world = World(at: moment)
        world.nodes[node.id] = node
        return world
    }
}
