import Foundation
import HaloKit
import HaloUI

/// The live graph and the History screen wired the way the window wires them: a key goes through the KeyMap
/// router, which steps chart 12 and hands History its commands, then the screen switch and History follow the
/// chart. A patch reaches the live graph, the model, then History. The clock stands still after the busy day,
/// and play runs only on `tick`.
@MainActor final class HistoryWindow {
    static let size = CGSize(width: 1440, height: 900)

    let hub: ArchiveHub
    let model: ShellModel
    /// The live graph.
    let scene: GraphScene
    let screens: ScreenSwitch
    let history: HistoryController
    let router: KeyRouter

    init(hub: ArchiveHub, now: Date? = nil) {
        self.hub = hub
        model = ShellModel(looks: ShellLooks())
        model.show(hub.live)
        scene = GraphScene(size: Self.size, looks: model.looks, layout: ForceLayout(runsInBackground: false))
        scene.textureScale = 1
        scene.show(hub.live)
        screens = ScreenSwitch(scene: scene)
        let moment = now ?? HistoryWindow.at("14:50:00")
        var options = HistoryOptions()
        options.calendar = .utc
        options.now = { moment }
        options.plays = false
        options.size = Self.size
        options.layout = ForceLayout(runsInBackground: false)
        history = HistoryController(hub: hub, model: model, options: options)
        history.scene.textureScale = 1
        router = KeyRouter(model: model, inspector: InspectorController(hub: hub), board: AskBoard(looks: ShellLooks()))
        history.chart = { [unowned self] event in self.step(event) }
        var actions = KeyActions()
        actions.history = { [unowned self] command in self.history.perform(command) }
        actions.zoom = { [unowned self] factor in self.shownScene.zoom(by: factor, at: self.shownScene.pose.center) }
        router.actions = actions
    }

    /// The scene the window shows: the graph as it was in History, the live graph elsewhere.
    var shownScene: GraphScene { model.ui.isHistory ? history.scene : scene }

    func step(_ event: UIEvent) {
        let before = model.ui
        model.handle(event)
        follow(from: before)
    }

    private func follow(from before: UIMachine) {
        screens.follow(model.ui)
        history.follow(model.ui, from: before)
    }

    /// A patch of the live World, as the hub feed hands it on.
    func feed(_ patch: WorldPatch) {
        scene.apply(patch)
        model.apply(patch)
        history.react(to: patch)
    }

    /// As the window does: the router runs the key's command, then History follows chart 12.
    @discardableResult
    func press(_ key: String) -> Bool {
        let before = model.ui
        let outcome = router.press(KeyChord(key) ?? KeyChord(key, []))
        follow(from: before)
        return outcome != .unused
    }

    /// Opens History and waits for its range.
    func open() async {
        press(UIKeys.history)
        await history.settle()
    }

    /// Presses a key and waits for the seeks it started.
    func pressAndSettle(_ key: String) async {
        press(key)
        await history.settle()
    }

    func node(named name: String) -> NodeID? {
        hub.live.nodes.values.first { $0.name == name }?.id
    }

    nonisolated static func at(_ time: String) -> Date {
        ISO8601DateFormatter().date(from: "2026-12-15T\(time)Z") ?? .distantPast
    }
}
