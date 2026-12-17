import Foundation
import HaloKit

/// Feeds the graph scene and the shell model from a hub. It subscribes before it reads the World,
/// so no patch falls between the two. A patch the World already holds applies again.
/// Patches set whole values, so the copies end the same.
@MainActor public final class HubFeed {
    public let scene: GraphScene
    public let model: ShellModel
    /// Runs after each patch reached the scene and the model, for what the window does in answer.
    public var onPatch: (WorldPatch) -> Void = { _ in }
    private let hub: any Hub
    private let patches: AsyncStream<WorldPatch>

    public init(scene: GraphScene, model: ShellModel, hub: any Hub) {
        self.scene = scene
        self.model = model
        self.hub = hub
        patches = hub.patches()
    }

    /// Shows the World, with the last 70 s of events for the activity bars.
    public func load() async {
        let world = await hub.world()
        let recent = DateInterval(start: world.at.addingTimeInterval(-ActivityMeter.window), end: world.at)
        scene.record((try? await hub.events(in: recent, about: nil)) ?? [])
        scene.show(world)
        model.show(world)
    }

    /// An intent from a surface of the window. A setting shows at once and its patch confirms it,
    /// because the patch waits behind every patch before it. A setting the hub refuses shows its stored value again.
    public func send(_ intent: Intent, from surface: SurfaceID) {
        let chosen = Self.setting(of: intent)
        if let chosen { show(chosen) }
        let hub = hub
        Task { [weak self] in
            guard case .refused = await hub.send(intent, from: surface), let chosen else { return }
            self?.retract(chosen)
        }
    }

    /// The model and the graph take a chosen setting now.
    private func show(_ chosen: Setting) {
        model.choose(chosen)
        draw(chosen)
    }

    /// The model and the graph go back to the stored value. A patch cannot take a key away,
    /// so the graph keeps a refused setting that Core never held.
    private func retract(_ refused: Setting) {
        model.refuse(refused)
        guard let stored = model.world.settings[refused.key] else { return }
        draw(Setting(key: refused.key, value: stored))
    }

    private func draw(_ setting: Setting) {
        var patch = WorldPatch(at: scene.world.at)
        patch.settings = [setting.key: setting.value]
        scene.apply(patch)
    }

    static func setting(of intent: Intent) -> Setting? {
        guard case .set(let setting) = intent else { return nil }
        return setting
    }

    /// Applies every patch until the hub's stream ends.
    public func follow() async {
        for await patch in patches {
            scene.apply(model.shown(patch))
            model.apply(patch)
            onPatch(patch)
        }
    }
}
