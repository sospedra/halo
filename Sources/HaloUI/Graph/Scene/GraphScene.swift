import HaloKit
import SpriteKit

/// The graph: one transparent SpriteKit scene with color fields, lines, nodes and labels.
/// It reads a World and the layout buffer, and nothing else. When nothing moves it closes its frame gate.
@MainActor public final class GraphScene: SKScene {
    public let gate = FrameGate()
    public let layout: ForceLayout
    public var looks: any LookSource
    public var options: GraphOptions {
        didSet {
            guard options != oldValue else { return }
            showOverlay()
            redraw(changed: true)
        }
    }
    /// The cost of each session at the start of today, for Cost for "today". The window loads it once a day.
    public var costBaseline: [NodeID: Decimal] = [:] { didSet { if costBaseline != oldValue { redraw(changed: true) } } }
    /// The wall clock. Captions count time from it between events. Tests pass a fixed one.
    public var wallClock: () -> Date = { Date() }
    public internal(set) var world = World(at: .distantPast)
    /// Patches applied, and frames drawn.
    public private(set) var patchCount = 0
    public internal(set) var frameCount = 0
    public var focused: NodeID? {
        didSet {
            guard focused != oldValue else { return }
            redraw(changed: true)
            accessibility.focusChanged(self)
        }
    }
    /// The project filter: every other project draws at 25%. Nil shows every project in full.
    public var projectFilter: ProjectID? { didSet { if projectFilter != oldValue { redraw(changed: true) } } }
    public internal(set) var hovered: NodeID?
    /// A scene that no view shows rests: it keeps the World it gets, redraws nothing and asks for no frames.
    /// The window rests the live graph while History shows. It draws the World it holds when it wakes.
    public var rests = false {
        didSet {
            guard rests != oldValue else { return }
            if rests { rest() } else { redraw(changed: true) }
        }
    }
    /// A click, a hover of 400 ms, an Option click and a secondary click on a node, for the window to act on.
    public var onSelect: ((NodeID?) -> Void)?
    public var onHover: ((NodeID?) -> Void)?
    public var onReference: ((NodeID) -> Void)?
    public var onMenu: ((NodeID, NSEvent) -> Void)?
    /// VoiceOver's elements and rotors, announcements, and the display settings the graph follows.
    public let accessibility = GraphAccessibility()

    let store: TextureStore
    let footprints = FootprintMaker()
    let timeline = Timeline()
    let rig = CameraRig()
    let fields = FieldLayer()
    let lineLayer = SKNode()
    let nodeLayer = SKNode()
    let labels = ProjectLabelLayer()
    var sprites: [NodeID: NodeSprite] = [:]
    var lines: [EdgeID: LineSprite] = [:]
    var drawings: [NodeID: NodeDrawing] = [:]
    var lineLooks: [EdgeID: LineLook] = [:]
    var positions: [NodeID: CGPoint] = [:]
    var activity = ActivityMeter()
    var topology = LayoutTopology()
    var orbits: [NodeID: NodeID] = [:]
    var layoutVersion = -1
    var awaitingLayout = false
    var receivedAt = Date()
    var animating: [NodeSprite] = []
    var followed: NodeID?
    /// The zoom a camera move is heading for. The layout makes room for the captions at that zoom while the camera moves,
    /// so a fit and the room it leaves agree as soon as the move ends. Nil when the camera rests.
    var layoutZoom: CGFloat?
    /// The chrome a held fit keeps the graph clear of, from `fit(clearOf:)` until the camera moves another way.
    var heldFit: GraphChrome?
    /// The layout's forces moved things on the last frame read, and the frame the held fit last looked.
    var layoutCooling = false
    var fitLooked = 0
    var gesture = Gesture.none
    var refreshTimer: Timer?

    /// A scene of a size. Its textures draw at 2 pixels per point until the view sets `textureScale`.
    public init(size: CGSize, looks: any LookSource, layout: ForceLayout = ForceLayout()) {
        self.looks = looks
        self.layout = layout
        options = GraphOptions()
        store = TextureStore(scale: 2)
        super.init(size: size)
        backgroundColor = .clear
        scaleMode = .fill
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        fields.zPosition = -100
        lineLayer.zPosition = -10
        labels.zPosition = 20
        for layer in [fields, lineLayer, nodeLayer, labels, rig.node] { addChild(layer) }
        camera = rig.node
    }

    required init?(coder: NSCoder) { nil }

    /// Pixels per point of the textures. The view sets it to its screen's scale.
    public var textureScale: CGFloat {
        get { store.scale }
        set {
            guard newValue != store.scale else { return }
            store.scale = newValue
            rebuildSprites()
        }
    }

    // MARK: - The World

    /// Shows a whole World, such as the first one from the hub.
    public func show(_ next: World) {
        let previous = world
        world = next
        receivedAt = wallClock()
        accessibility.worldChanged(self, from: previous)
        redraw(changed: true, previous: previous)
    }

    /// Applies one patch from the hub.
    public func apply(_ patch: WorldPatch) {
        for id in patch.touchedNodes { activity.record(id, at: patch.at) }
        patchCount += 1
        show(world.applying(patch))
    }

    /// Counts recent events into the activity bars, such as the last 70 s of history at launch.
    public func record(_ events: [Event]) {
        activity.record(events)
        redraw(changed: false)
    }

    /// The display time: World.at plus the wall time since it arrived.
    var now: Date { world.at.addingTimeInterval(max(0, wallClock().timeIntervalSince(receivedAt))) }

    func context() -> DrawingContext {
        var context = DrawingContext(world: world, now: now)
        context.options = options
        context.zoom = rig.pose.zoom
        context.hovered = hovered
        context.focused = focused
        context.filter = projectFilter
        context.costBaseline = costBaseline
        context.labelledBranches = Set(projectLabels().filter { $0.lines.count > 1 }.map(\.project))
        activity.prune(before: context.now)
        for node in world.nodes.values where node.kind == .session || node.kind == .teammate {
            context.activity[node.id] = activity.bars(node.id, now: context.now)
        }
        return context
    }

    /// One label per project with a session on the graph.
    func projectLabels() -> [ProjectLabelLayer.Label] {
        let sessions = world.nodes.values.filter { node in
            (node.kind == .session || node.kind == .teammate) && node.owner == nil && looks.look(of: node) != .gone
        }
        return ProjectLabelLayer.labels(sessions)
    }

    /// Rebuilds every drawing from the World. Opens the gate when anything changed.
    func redraw(changed: Bool, previous: World? = nil) {
        guard !rests else { return }
        let context = context()
        var next: [NodeID: NodeDrawing] = [:]
        for node in world.nodes.values { next[node.id] = NodeDrawing.make(node, looks.look(of: node), in: context) }
        let nodesChanged = next != drawings
        syncNodes(next)
        syncLines(context, previous: previous)
        syncLayers(context)
        syncDimming(context)
        applyDetail()
        syncLayout()
        if changed || nodesChanged { open() }
    }

    /// Advanced › Performance overlay: the frame rate and the counts of nodes and draws.
    func showOverlay() {
        guard let view else { return }
        view.showsFPS = options.performanceOverlay
        view.showsNodeCount = options.performanceOverlay
        view.showsDrawCount = options.performanceOverlay
    }

    /// Far out, lines inside a project hide and tiny nodes draw their shape alone, so a graph of thousands of
    /// nodes stays in its frame budget. At zoom 0.4 and closer everything draws as the spec shows it.
    func applyDetail() {
        let zoom = rig.pose.zoom
        let far = zoom < Metrics.farZoom
        for (id, sprite) in sprites {
            let radius = CGFloat(drawings[id]?.radius ?? 0) * zoom
            sprite.setTiny(far && radius < Metrics.tinyRadius, store: store)
        }
        for (id, line) in lines { line.isHidden = far && isInternal(id) }
        animating = drawings.compactMap { id, drawing in drawing.animates ? sprites[id] : nil }.filter { !$0.isTiny }
    }

    /// A line between two nodes of one project.
    private func isInternal(_ id: EdgeID) -> Bool {
        guard let edge = world.edges[id], let from = world.nodes[edge.from], let to = world.nodes[edge.to] else { return false }
        return from.project == to.project
    }

    func open() {
        guard !rests else { return }
        refreshTimer?.invalidate()
        refreshTimer = nil
        gate.set(open: true)
    }

    private func rest() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        gate.set(open: false)
    }

    // MARK: - Reading

    /// What a node draws now, or nil when it is not on the graph.
    public func drawing(of id: NodeID) -> NodeDrawing? { drawings[id] }
    /// What a line draws now.
    public func line(of id: EdgeID) -> LineDrawing? { lines[id]?.drawing }
    /// The swell of a line now: its position along the line and its gain, or nil when none runs.
    public func swell(of id: EdgeID) -> (position: Double, gain: Double)? {
        guard let swell = lines[id]?.swell, swell.gain > 0 else { return nil }
        return swell
    }
    /// Where a node is in the scene.
    public func position(of id: NodeID) -> CGPoint? { positions[id] }
    /// The camera.
    public var pose: CameraPose { rig.pose }
    /// How many color fields draw.
    public var fieldCount: Int { fields.count }
    /// The lines of a project's label: its name, and the branch all its sessions share.
    public func projectLabel(_ project: ProjectID) -> [CaptionLine] {
        projectLabels().first { $0.project == project }?.lines ?? []
    }
    /// The opacity the whole node draws at now: how far it has appeared, times the project filter's share.
    public func opacity(of id: NodeID) -> Double? { sprites[id].map { Double($0.alpha) } }
    /// The glow opacity of a node now, with its breath and a delivered message's rise.
    public func glow(of id: NodeID) -> Double? { sprites[id].map(\.glowAlpha) }
}
