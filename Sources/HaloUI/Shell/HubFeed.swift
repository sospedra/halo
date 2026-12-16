import Foundation
import HaloKit

/// Feeds a graph scene from a hub. It subscribes before it reads the World, so no patch falls between the two.
/// A patch the World already holds applies again. Patches set whole values, so the copy ends the same.
@MainActor public final class HubFeed {
    public let scene: GraphScene
    private let hub: any Hub
    private let patches: AsyncStream<WorldPatch>

    public init(scene: GraphScene, hub: any Hub) {
        self.scene = scene
        self.hub = hub
        patches = hub.patches()
    }

    /// Shows the World, with the last 70 s of events for the activity bars.
    public func load() async {
        let world = await hub.world()
        let recent = DateInterval(start: world.at.addingTimeInterval(-ActivityMeter.window), end: world.at)
        scene.record((try? await hub.events(in: recent, about: nil)) ?? [])
        scene.show(world)
    }

    /// Applies every patch until the hub's stream ends.
    public func follow() async {
        for await patch in patches { scene.apply(patch) }
    }
}
