import HaloKit
import SpriteKit
import SwiftUI

/// The graph screen without its chrome. Layers, from the back: the mesh, one transparent SpriteKit scene
/// with fields, lines, nodes and labels, then the grain. Cards and tooltips go over it, anchored to node positions.
public struct GraphView: View {
    private let scene: GraphScene
    private let sky: SkyLook

    public init(scene: GraphScene, sky: SkyLook = SkyLook()) {
        self.scene = scene
        self.sky = sky
    }

    public var body: some View {
        ZStack {
            SkyView(look: sky)
            GraphSurface(scene: scene)
            GrainView(look: sky)
        }
    }
}

/// The SpriteKit view of the scene. It pauses while the scene's frame gate is closed.
public struct GraphSurface: NSViewRepresentable {
    let scene: GraphScene

    public init(scene: GraphScene) { self.scene = scene }

    public func makeNSView(context: Context) -> GraphSKView {
        let view = GraphSKView(frame: .zero)
        view.host(scene)
        return view
    }

    public func updateNSView(_ view: GraphSKView, context: Context) {
        if view.scene !== scene { view.host(scene) }
    }
}

/// An SKView that draws over the sky, at the display's rate, and only while the scene needs frames.
public final class GraphSKView: SKView {
    private var tracking: NSTrackingArea?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        allowsTransparency = true
        ignoresSiblingOrder = true
        shouldCullNonVisibleNodes = true
    }

    required init?(coder: NSCoder) { nil }

    /// Shows a scene and pauses whenever its gate closes.
    public func host(_ scene: GraphScene) {
        scene.gate.onChange = { [weak self] open in self?.isPaused = !open }
        scene.scaleMode = .resizeFill
        presentScene(scene)
        scene.showOverlay()
        isPaused = !scene.gate.isOpen
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, let scene = scene as? GraphScene else { return }
        scene.textureScale = window.backingScaleFactor
        preferredFramesPerSecond = window.screen?.maximumFramesPerSecond ?? 60
        // Each drawable is the window's size, 20 MB on a Retina screen. A frame takes a few ms, so a third buys nothing.
        (layer as? CAMetalLayer)?.maximumDrawableCount = 2
        scene.accessibility.hosted(scene)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    public override func mouseMoved(with event: NSEvent) { scene?.mouseMoved(with: event) }
    public override func scrollWheel(with event: NSEvent) { scene?.scrollWheel(with: event) }
    public override func magnify(with event: NSEvent) { scene?.magnify(with: event) }
}

/// Feeds a scene from a hub: the World, the last 70 s of events for the activity bars, then every patch.
@MainActor public final class GraphFeed {
    public let scene: GraphScene
    private let hub: any Hub

    public init(scene: GraphScene, hub: any Hub) {
        self.scene = scene
        self.hub = hub
    }

    /// Runs until the hub's patch stream ends.
    public func run() async {
        let world = await hub.world()
        let recent = DateInterval(start: world.at.addingTimeInterval(-ActivityMeter.window), end: world.at)
        scene.record((try? await hub.events(in: recent, about: nil)) ?? [])
        scene.show(world)
        for await patch in hub.patches() {
            scene.apply(patch)
        }
    }
}
