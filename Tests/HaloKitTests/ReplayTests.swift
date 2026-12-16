import HaloKit
import XCTest

/// Reducer snapshots: a recorded log replays through `reduce` to a stored World.
/// Run with HALO_RECORD=1 to write the stored World again after a deliberate change.
final class ReplayTests: XCTestCase {
    /// The repository root. This file is Tests/HaloKitTests/ReplayTests.swift.
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func load(_ path: String) throws -> [Event] {
        let text = try String(contentsOf: root.appending(path: path), encoding: .utf8)
        let decoder = HaloJSON.decoder()
        return try text.split(whereSeparator: \.isNewline).map { try decoder.decode(Event.self, from: Data($0.utf8)) }
    }

    static func replay(_ events: [Event]) -> (World, [Effect]) {
        events.reduce((World(at: .distantPast), [Effect]())) { result, event in
            let (world, effects) = reduce(result.0, event)
            return (world, result.1 + effects)
        }
    }

    func test_busyDayReplaysToStoredWorld() throws {
        let (world, _) = Self.replay(try Self.load("Fixtures/logs/busy-day.jsonl"))
        let stored = Self.root.appending(path: "Fixtures/1a/busy-day-world.json")
        if ProcessInfo.processInfo.environment["HALO_RECORD"] == "1" {
            try HaloJSON.encoder().encode(world).write(to: stored)
        }
        let expected = try HaloJSON.decoder().decode(World.self, from: Data(contentsOf: stored))
        for id in Set(expected.nodes.keys).union(world.nodes.keys) {
            XCTAssertEqual(world.nodes[id], expected.nodes[id], id.raw)
        }
        XCTAssertEqual(world, expected)
    }

    func test_replayIsDeterministic() throws {
        let events = try Self.load("Fixtures/logs/busy-day.jsonl")
        let (first, firstEffects) = Self.replay(events)
        let (second, secondEffects) = Self.replay(events)
        XCTAssertEqual(first, second)
        XCTAssertEqual(firstEffects, secondEffects)
    }
}
