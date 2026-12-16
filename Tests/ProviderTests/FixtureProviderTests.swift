import HaloFixtures
import HaloKit
import XCTest

final class FixtureProviderTests: XCTestCase {
    /// The repository root. This file is Tests/ProviderTests/FixtureProviderTests.swift.
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var busyDay: URL { root.appending(path: "Fixtures/logs/busy-day.jsonl") }

    func test_R18_fixtureProviderReplaysBusyDay() async throws {
        let lines = try String(contentsOf: busyDay, encoding: .utf8).split(whereSeparator: \.isNewline).count
        let provider = FixtureProvider(log: busyDay, speed: .instant)
        var world = World(at: .distantPast)
        var replayed: [Event] = []
        for await event in provider.events() {
            let (next, effects) = reduce(world, event)
            XCTAssertEqual(effects, [.persist(event), .publish(WorldPatch(at: event.at))])
            world = next
            replayed.append(event)
        }
        XCTAssertGreaterThan(lines, 200)
        XCTAssertEqual(replayed.count, lines)
        XCTAssertEqual(Set(replayed.map(\.id)).count, lines)
        XCTAssertEqual(world.at, replayed.last?.at)
        XCTAssertEqual(replayed.map(\.at), replayed.map(\.at).sorted())
    }

    func test_replaySpeedDividesTheRecordedGaps() {
        XCTAssertEqual(ReplaySpeed.times(10).wait(after: 30), .seconds(3))
        XCTAssertEqual(ReplaySpeed.times(10).wait(after: -5), .zero)
        XCTAssertEqual(ReplaySpeed.instant.wait(after: 30), .zero)
    }

    func test_fixtureProviderOffersNoControl() async {
        let provider = FixtureProvider(log: busyDay)
        XCTAssertEqual(provider.capabilities, [])
        let result = await provider.perform(.interrupt(NodeID("claude-code/session/1")))
        XCTAssertEqual(result, .unsupported)
        let checks = await provider.health()
        XCTAssertEqual(checks.map(\.passed), [true])
    }
}
