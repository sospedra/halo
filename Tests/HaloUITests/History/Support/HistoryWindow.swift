import Foundation
import HaloKit
import HaloUI

/// The History screen wired the way the window wires it: a key steps chart 12 first, then History follows
/// the chart and takes the key. The clock stands still at the end of the busy day, and play runs only on `tick`.
@MainActor final class HistoryWindow {
    static let size = CGSize(width: 1440, height: 900)

    let hub: ArchiveHub
    let model: ShellModel
    let history: HistoryController

    init(hub: ArchiveHub, now: Date? = nil) {
        self.hub = hub
        model = ShellModel(looks: ShellLooks())
        model.show(hub.live)
        let moment = now ?? HistoryWindow.at("14:50:00")
        var options = HistoryOptions()
        options.calendar = .utc
        options.now = { moment }
        options.plays = false
        options.size = Self.size
        options.layout = ForceLayout(runsInBackground: false)
        history = HistoryController(hub: hub, model: model, options: options)
        history.scene.textureScale = 1
        history.chart = { [unowned self] event in self.step(event) }
    }

    func step(_ event: UIEvent) {
        let before = model.ui
        model.handle(event)
        history.follow(model.ui, from: before)
    }

    /// As the window does: chart 12 takes the key, History follows it, then History takes the key.
    @discardableResult
    func press(_ key: String) -> Bool {
        let before = model.ui
        model.handle(.key(key))
        history.follow(model.ui, from: before)
        let used = history.press(key)
        return used || model.ui != before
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
