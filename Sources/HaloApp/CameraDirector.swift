import Foundation
import HaloKit
import HaloUI

/// Moves the graph camera the way the camera region of chart 12 says: fit, free or following.
/// While the inspector is open, fits and centers use the space left of the panel.
@MainActor final class CameraDirector {
    /// In fit, new nodes trigger a fit after this long, so a busy stream moves the camera once a second at most.
    static let refitDelay: Duration = .seconds(1)

    private let scene: GraphScene
    private var mode = CameraMode.fit
    private var pending: Task<Void, Never>?

    init(scene: GraphScene) {
        self.scene = scene
    }

    func follow(_ ui: UIMachine, from before: UIMachine, inset: CGFloat, newest: NodeID?) {
        mode = ui.camera
        if ui.fits != before.fits { fit(inset: inset) }
        guard ui.camera != before.camera else { return }
        scene.follow(ui.camera == .following ? newest : nil)
    }

    func react(to patch: WorldPatch, ui: UIMachine, inset: CGFloat, newest: NodeID?) {
        switch ui.camera {
        case .fit where !patch.nodes.isEmpty || !patch.removedNodes.isEmpty: fitSoon(inset: inset)
        case .following: scene.follow(newest)
        default: break
        }
    }

    /// Eases the node to the middle of the space the inspector leaves.
    func center(on node: NodeID, inset: CGFloat) {
        guard let point = scene.position(of: node) else { return }
        scene.move(to: CameraPlan.center(point, zoom: scene.pose.zoom, inset: inset))
    }

    /// Fits again in fit, such as after the inspector closes.
    func refit(inset: CGFloat) {
        guard mode == .fit else { return }
        fit(inset: inset)
    }

    func fitSoon(inset: CGFloat) {
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.refitDelay)
            guard let self, mode == .fit else { return }
            pending = nil
            fit(inset: inset)
        }
    }

    private func fit(inset: CGFloat) {
        guard let bounds = scene.contentBounds() else { return }
        scene.move(to: CameraPlan.fit(bounds, in: scene.size, inset: inset))
    }
}
