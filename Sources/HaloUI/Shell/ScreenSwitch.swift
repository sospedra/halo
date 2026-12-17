import HaloKit
import SwiftUI

/// The window shows one screen at a time, as the view region of chart 12 says: the live graph, or History.
/// While History shows, the live graph rests: no view hosts its scene, and it asks for no frames.
/// Chart 12 holds the camera, the inspector and the focus of the graph meanwhile, so ⌘1 returns to it as it was.
@MainActor public final class ScreenSwitch {
    private let scene: GraphScene

    /// `scene` is the live graph.
    public init(scene: GraphScene) {
        self.scene = scene
    }

    /// Follows the view region after the window stepped chart 12.
    public func follow(_ ui: UIMachine) {
        scene.rests = ui.isHistory
    }
}

/// The screen under the window's chrome: History, or the live graph. Only one of them is in the window.
public struct ScreenStage: View {
    let model: ShellModel
    let scene: GraphScene
    let history: HistoryController
    let sky: SkyLook

    public init(model: ShellModel, scene: GraphScene, history: HistoryController, sky: SkyLook = SkyLook()) {
        self.model = model
        self.scene = scene
        self.history = history
        self.sky = sky
    }

    public var body: some View {
        if model.ui.isHistory {
            HistoryScreen(history: history, sky: sky)
        } else {
            GraphView(scene: scene, sky: sky)
        }
    }
}
