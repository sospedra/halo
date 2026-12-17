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

/// An SKView that draws over the sky, at the display's rate, and only while the scene needs frames and a person
/// can see its window. A window that is minimized, hidden with its app or covered by other windows asks for none.
public final class GraphSKView: SKView {
    private var tracking: NSTrackingArea?
    private var watches: [any NSObjectProtocol] = []
    /// The view was in a window once. When it leaves, as when History takes the window, nobody sees its scene.
    private var wasInWindow = false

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
        scene.isVisible = WindowSight.shows(window)
        isPaused = !scene.gate.isOpen
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watch(window)
        guard let scene = scene as? GraphScene else { return }
        scene.isVisible = window == nil && wasInWindow ? false : WindowSight.shows(window)
        guard let window else { return }
        wasInWindow = true
        scene.textureScale = window.backingScaleFactor
        preferredFramesPerSecond = window.screen?.maximumFramesPerSecond ?? 60
        scene.accessibility.hosted(scene)
    }

    /// Follows what hides and shows the window: other windows over it, the Dock, the app, another Space.
    private func watch(_ window: NSWindow?) {
        let center = NotificationCenter.default
        for watch in watches { center.removeObserver(watch) }
        watches = []
        guard let window else { return }
        let names: [(Notification.Name, AnyObject)] = [
            (NSWindow.didChangeOcclusionStateNotification, window), (NSWindow.didMiniaturizeNotification, window),
            (NSWindow.didDeminiaturizeNotification, window), (NSApplication.didHideNotification, NSApplication.shared),
            (NSApplication.didUnhideNotification, NSApplication.shared),
        ]
        watches = names.map { name, object in
            center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sightChanged() }
            }
        }
    }

    private func sightChanged() {
        let shows = WindowSight.shows(window)
        sizeDrawables(shows: shows)
        (scene as? GraphScene)?.isVisible = shows
    }

    /// The Metal layer SpriteKit draws into.
    private var metalLayer: CAMetalLayer? {
        (layer as? CAMetalLayer) ?? layer?.sublayers?.compactMap { $0 as? CAMetalLayer }.first
    }

    /// A window nobody sees needs no pixels: its drawables shrink to one pixel, and take their size back
    /// before the first frame when it shows again. Three drawables of a 14-inch window hold 66 MB.
    private func sizeDrawables(shows: Bool) {
        guard let metalLayer else { return }
        let scale = window?.backingScaleFactor ?? 1
        let full = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        metalLayer.drawableSize = shows ? full : CGSize(width: 1, height: 1)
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

/// Whether a person can see a window now.
@MainActor public enum WindowSight {
    /// A view in no window follows its scene alone. A window shows while it is on screen, not covered whole,
    /// not minimized, and its app is not hidden.
    public static func shows(_ window: NSWindow?) -> Bool {
        guard let window else { return true }
        return window.occlusionState.contains(.visible) && !window.isMiniaturized && !NSApplication.shared.isHidden
    }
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
