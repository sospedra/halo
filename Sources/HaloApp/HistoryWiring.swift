import Foundation
import HaloUI

extension HistoryOptions {
    /// A replay run reads now from the World, so the recorded day reads as today.
    @MainActor static func app(_ options: LaunchOptions, model: ShellModel) -> HistoryOptions {
        var history = HistoryOptions()
        if options.replay != nil { history.now = { [model] in model.world.at } }
        return history
    }
}

extension Shell {
    /// The scene the window shows: the graph as it was in History, the live graph elsewhere.
    var shownScene: GraphScene { model.ui.isHistory ? history.scene : scene }

    /// `--history` opens the window on History, such as for a snapshot of that screen.
    func openHistoryIfAsked() {
        guard options.history, !model.ui.isHistory else { return }
        handle(.key(UIKeys.history))
    }
}
