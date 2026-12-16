import Foundation
import HaloFixtures
import HaloKit
import HaloUI

/// Scenes over the fixture worlds, with a fixed clock, as the tests use them.
@MainActor enum Scenes {
    /// The board's window size.
    static let board = CGSize(width: 1440, height: 900)

    static func world(_ name: String) throws -> World {
        let data = try Data(contentsOf: Checkout.fixtures.appending(path: "worlds/\(name).json"))
        return try HaloJSON.decoder().decode(World.self, from: data)
    }

    /// The events of the busy day in the 70 s before a moment, for the activity bars.
    static func recentEvents(before moment: Date) throws -> [Event] {
        let events = try FixtureProvider.load(Checkout.fixtures.appending(path: "logs/busy-day.jsonl"))
        return events.filter { $0.at <= moment && moment.timeIntervalSince($0.at) < 70 }
    }

    /// A scene on a World, with a wall clock that stands still, so captions read World.at.
    static func scene(_ world: World, options: GraphOptions = GraphOptions(), background: Bool = false) -> GraphScene {
        let scene = GraphScene(size: board, looks: StateTableLooks(), layout: ForceLayout(runsInBackground: background))
        scene.textureScale = 1
        let frozen = Date(timeIntervalSinceReferenceDate: 0)
        scene.wallClock = { frozen }
        scene.options = options
        scene.show(world)
        return scene
    }
}
