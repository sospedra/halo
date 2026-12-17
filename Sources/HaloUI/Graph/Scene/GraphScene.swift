import HaloKit
import SpriteKit

/// The graph: one transparent SpriteKit scene with color fields, lines, nodes and labels.
/// It reads a World and the layout buffer, and nothing else. A patch marks the nodes and lines it touches, and the
/// next frame draws those again, once. When nothing moves, or no window shows it, the scene closes its frame gate.
@MainActor public final class GraphScene: SKScene {
    public let gate = FrameGate()
    public let layout: ForceLayout
    public var looks: any LookSource
    public var options: GraphOptions {
        didSet {
            guard options != oldValue else { return }
            showOverlay()
            redrawEverything()
        }
    }
    /// The cost of each session at the start of today, for Cost for "today". The window loads it once a day.
    public var costBaseline: [NodeID: Decimal] = [:] { didSet { if costBaseline != oldValue { redraw(index.agents) } } }
    /// The wall clock. Captions count time from it between events. Tests pass a fixed one.
    public var wallClock: () -> Date = { Date() }
    public internal(set) var world = World(at: .distantPast)
    /// Patches applied, and frames drawn.
    public private(set) var patchCount = 0
    public internal(set) var frameCount = 0
    /// The work done so far: passes over the World, drawings made, changes sent to the layout.
    public internal(set) var work = SceneWork()
    public var focused: NodeID? {
        didSet {
            guard focused != oldValue else { return }
            redraw([oldValue, focused].compactMap { $0 })
            accessibility.focusChanged(self)
        }
    }
    /// The project filter: every other project draws at 25%. Nil shows every project in full.
    public var projectFilter: ProjectID? { didSet { if projectFilter != oldValue { redrawEverything() } } }
    public internal(set) var hovered: NodeID?
    /// A window shows the scene. While none does, the scene asks for no frame and keeps what changed,
    /// and its first frame after brings it in line in one step.
    public var isVisible = true {
        didSet {
            guard isVisible != oldValue else { return }
            if isVisible { redraw(index.agents) }
            layout.hold(rests || !isVisible)
            gate.set(visible: isVisible)
        }
    }
    /// A scene that no view shows rests: it keeps the World it gets, draws nothing and asks for no frames.
    /// The window rests the live graph while History shows. It draws the World it holds when it wakes.
    public var rests = false {
        didSet {
            guard rests != oldValue else { return }
            layout.hold(rests || !isVisible)
            if rests { stopFrames() } else { redrawEverything() }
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
    /// Where the still layout keeps each project's label: the middle of its bottom edge.
    var labelOrigins: [ProjectID: CGPoint] = [:]
    var activity = ActivityMeter()
    var index = SceneIndex()
    var book = LabelBook()
    var debt = SceneDebt()
    /// What the layout last heard of each node, each line and each label, to send it only what differs.
    var layoutNodes: [NodeID: LayoutNode] = [:]
    var layoutLinks: [EdgeID: LayoutLink] = [:]
    var layoutLabels: [ProjectID: CGSize] = [:]
    var layoutMotion: LayoutMotion?
    var layoutScale: CGFloat = 0
    /// The owned thing each owns line turns around its working owner.
    var orbitLines: [EdgeID: NodeID] = [:]
    var orbits: [NodeID: NodeID] = [:]
    var layoutVersion = -1
    var awaitingLayout = false
    var receivedAt = Date()
    /// The World's time when every session last drew its time in state.
    var clockDrawn = Date.distantPast
    var animating: [NodeID: NodeSprite] = [:]
    var followed: NodeID?
    /// The zoom a camera move is heading for. The lively layout makes room for the captions at that zoom while
    /// the camera moves, so a fit and the room it leaves agree as soon as the move ends. Nil when the camera rests.
    var layoutZoom: CGFloat?
    /// The chrome a held fit keeps the graph clear of, from `fit(clearOf:)` until the camera moves another way.
    var heldFit: GraphChrome?
    /// The layout's forces moved things on the last frame read, and whether anything a fit reads changed since it looked.
    var layoutCooling = false
    var fitLooked = 0
    var boundsChanged = true
    var gesture = Gesture.none
    var refreshTimer: Timer?
    /// The camera at rest: the zoom the captions, the labels and the textures were last drawn for.
    var rest = CameraRest()
    /// Sprites that wait to draw again at the sharpness the zoom asks, the ones in view first.
    var blurred: [NodeID] = []
    /// The frames of the marks in the view, kept while nothing that places them changed. The node cards ask
    /// for them on every frame while a request waits.
    var marksKept: (stamp: MarksStamp, frames: [CGRect])?
    /// The pass that runs now draws what came while no window showed the scene.
    var catchingUp = false
    /// Changes show with their motion while a window shows the scene and the change came in its sight.
    var animates: Bool { isVisible && !catchingUp }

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

    /// Pixels per point of the textures at zoom 1. The view sets it to its screen's scale.
    public var textureScale: CGFloat {
        get { store.scale }
        set {
            guard newValue != store.scale else { return }
            store.scale = newValue
            rebuildSprites()
        }
    }

    // MARK: - The World

    /// Shows a whole World, such as the first one from the hub. Every node draws again, at once.
    public func show(_ next: World) {
        let previous = world
        for edge in next.edges.values where debt.before[edge.id] == nil { debt.before[edge.id] = previous.edges[edge.id]?.last }
        world = next
        index = SceneIndex(next)
        receivedAt = wallClock()
        accessibility.worldChanged(self, from: previous)
        redrawEverything()
        if !rests { flush() }
    }

    /// Takes one patch from the hub. The World changes at once. The sprites follow on the next frame,
    /// with every other patch that came before it.
    public func apply(_ patch: WorldPatch) {
        patchCount += 1
        let waiting = accessibility.waiting(self, before: patch)
        debt.unseen = debt.unseen || !isVisible || rests
        note(patch)
        world.apply(patch)
        receivedAt = wallClock()
        accessibility.patched(self, patch, waiting: waiting)
        if !debt.isEmpty { open() }
    }

    /// Marks what a patch touches: its nodes and lines, and what a new color of a session repaints.
    private func note(_ patch: WorldPatch) {
        for node in patch.nodes {
            index.note(node)
            debt.nodes.insert(node.id)
        }
        for id in patch.removedNodes {
            index.drop(node: id)
            debt.nodes.insert(id)
        }
        for edge in patch.edges {
            if debt.before[edge.id] == nil { debt.before[edge.id] = world.edges[edge.id]?.last }
            index.note(edge)
            debt.edges.insert(edge.id)
        }
        debt.edges.formUnion(patch.removedEdges)
        for id in patch.colors.keys { debt.nodes.formUnion([id] + index.family(of: id)) }
        if options.costFor == .all, !patch.nodes.isEmpty { debt.nodes.formUnion(index.agents) }
        for id in patch.touchedNodes { activity.record(id, at: patch.at) }
        if patch.hidden != nil { debt.everything = true }
    }

    /// Captions count time in seconds at their finest, so the sessions draw again when the display time moved
    /// this far. A frame and a read of the scene check the clock. A patch does not, so its cost is its own.
    static let clockStep = 1.0

    func tickClock() {
        guard abs(now.timeIntervalSince(clockDrawn)) >= Self.clockStep else { return }
        debt.nodes.formUnion(index.agents)
    }

    /// Brings the sprites in line with the World and the clock, in full, before something reads them.
    func settle() {
        tickClock()
        flush()
    }

    /// Counts recent events into the activity bars, such as the last 70 s of history at launch.
    public func record(_ events: [Event]) {
        activity.record(events)
        redraw(index.agents)
    }

    /// Brings the sprites in line with every patch that waits, as the next frame would, in full.
    public func catchUp() { flush() }

    /// The display time: World.at plus the wall time since it arrived.
    var now: Date { world.at.addingTimeInterval(max(0, wallClock().timeIntervalSince(receivedAt))) }

    /// What every drawing of one pass reads. The bars of a session join it when its drawing is made.
    func context() -> DrawingContext {
        var context = DrawingContext(world: world, now: now)
        context.options = options
        context.zoom = rest.zoom
        context.hovered = hovered
        context.focused = focused
        context.filter = projectFilter
        context.costBaseline = costBaseline
        context.labelledBranches = book.branched
        context.looks = looks
        return context
    }

    /// One label per project with a session on the graph.
    func projectLabels() -> [ProjectLabelLayer.Label] { book.sorted }

    /// Marks nodes to draw again on the next frame.
    func redraw(_ ids: some Sequence<NodeID>) {
        debt.nodes.formUnion(ids)
        if !debt.isEmpty { open() }
    }

    /// Marks every node and line to draw again on the next frame.
    func redrawEverything() {
        debt.everything = true
        open()
    }

    /// Advanced › Performance overlay: the frame rate and the counts of nodes and draws.
    func showOverlay() {
        guard let view else { return }
        view.showsFPS = options.performanceOverlay
        view.showsNodeCount = options.performanceOverlay
        view.showsDrawCount = options.performanceOverlay
    }

    func open() {
        guard !rests else { return }
        refreshTimer?.invalidate()
        refreshTimer = nil
        gate.set(open: true)
    }

    private func stopFrames() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        gate.set(open: false)
    }

    // MARK: - Reading

    /// What a node draws now, or nil when it is not on the graph.
    public func drawing(of id: NodeID) -> NodeDrawing? {
        settle()
        return drawings[id]
    }
    /// What a line draws now.
    public func line(of id: EdgeID) -> LineDrawing? {
        settle()
        return lines[id]?.drawing
    }
    /// The swell of a line now: its position along the line and its gain, or nil when none runs.
    public func swell(of id: EdgeID) -> (position: Double, gain: Double)? {
        settle()
        guard let swell = lines[id]?.swell, swell.gain > 0 else { return nil }
        return swell
    }
    /// Where a node is in the scene.
    public func position(of id: NodeID) -> CGPoint? { positions[id] }
    /// The camera.
    public var pose: CameraPose { rig.pose }
    /// How many color fields draw.
    public var fieldCount: Int {
        settle()
        return fields.count
    }
    /// The lines of a project's label: its name, and the branch all its sessions share.
    public func projectLabel(_ project: ProjectID) -> [CaptionLine] {
        settle()
        return book.labels[project]?.lines ?? []
    }
    /// The opacity the whole node draws at now: how far it has appeared, times the project filter's share.
    public func opacity(of id: NodeID) -> Double? {
        settle()
        return sprites[id].map { Double($0.alpha) }
    }
    /// The glow opacity of a node now, with its breath and a delivered message's rise.
    public func glow(of id: NodeID) -> Double? {
        settle()
        return sprites[id].map(\.glowAlpha)
    }
    /// Pixels per point of a node's name as it draws now. It reaches the screen's scale times the zoom
    /// once the camera rests, so the name is sharp.
    public func nameDensity(of id: NodeID) -> CGFloat? {
        settle()
        return sprites[id]?.nameDensity
    }
    /// The bytes of the textures the scene keeps beyond those its sprites show.
    public var textureBytes: Int { store.bytes }
}

/// What the frames of the marks depend on: the drawings, the layout, the text scale, the textures and the camera.
struct MarksStamp: Equatable {
    let passes: Int
    let layout: Int
    let text: Int
    let sharp: Int
    let pose: CameraPose
    let size: CGSize
}

/// The camera as the scene last drew for it: the zoom of its captions and textures, and whether a gesture moved it since.
struct CameraRest {
    var zoom: CGFloat = 1
    /// How much finer than the screen scale the sprites in view draw at this zoom.
    var sharpness: CGFloat = 1
    /// A scroll, a pinch or a key moved the camera, and the frame that sees it has not run yet.
    var moved = false
    /// The scene time at which the camera counts as at rest, while a gesture runs.
    var restsAt: TimeInterval?

    var isMoving: Bool { moved || restsAt != nil }
}
