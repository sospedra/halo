import AppKit
import HaloKit
import SpriteKit

/// The pictures of the lesson steps. The graph's own sprites draw them: NodeSprite and LineSprite take a
/// NodeDrawing or a LineDrawing of a sample World, as in the sky, and an offscreen SpriteKit view renders them.
@MainActor enum Specimens {
    enum Shape: String, CaseIterable { case subagent, process, server, connection, file }
    enum Line: String, CaseIterable { case owns, uses, talks, failed }

    private static var cache: [String: CGImage] = [:]

    /// Pixels per point of every picture.
    static var scale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

    /// The Halo mark of step 1: a working session with no name.
    static func mark() -> CGImage? {
        let side = 2 * reach(Metrics.Onboarding.markRadius)
        return cached("mark") {
            render(CGSize(width: side, height: side)) { scene, store in
                var drawing = SampleSky.drawing(SampleSky.mark)
                drawing.name = nil
                drawing.captions = []
                scene.addChild(sprite(drawing, at: CGPoint(x: side / 2, y: side / 2), store))
            }
        }
    }

    /// How the session of step 4 draws, from the choices of the step: Names, and Details with the pointer.
    struct SessionLook: Hashable {
        var curvedNames = false
        var showsDetails = false

        var options: GraphOptions {
            var options = GraphOptions()
            options.curvedNames = curvedNames
            options.secondLine = showsDetails ? .always : .never
            return options
        }
    }

    /// The session of step 4, with its name and captions.
    static func session(_ look: SessionLook) -> CGImage? {
        let canvas = Metrics.Onboarding.lessonCanvas
        return cached("session.\(look.curvedNames).\(look.showsDetails)") {
            render(canvas) { scene, store in
                let top = reach(Metrics.Onboarding.lessonRadius)
                let drawing = SampleSky.drawing(SampleSky.perf, options: look.options)
                scene.addChild(sprite(drawing, at: CGPoint(x: canvas.width / 2, y: canvas.height - top), store))
            }
        }
    }

    /// An old session of step 5: the dormant outline, without its name.
    static func oldSession() -> CGImage? {
        let canvas = Metrics.Onboarding.oldSessionCanvas
        return cached("oldSession") {
            render(canvas) { scene, store in
                var drawing = SampleSky.drawing(SampleSky.old)
                drawing.name = nil
                scene.addChild(sprite(drawing, at: CGPoint(x: canvas.width / 2, y: canvas.height / 2), store))
            }
        }
    }

    /// One shape of step 5, without its label: the card names it.
    static func shape(_ shape: Shape) -> CGImage? {
        let canvas = Metrics.Onboarding.shapeCanvas
        return cached("shape." + shape.rawValue) {
            render(canvas) { scene, store in
                var drawing = SampleSky.drawing(SampleSky.node(of: shape))
                drawing.captions = []
                drawing.name = nil
                scene.addChild(sprite(drawing, at: CGPoint(x: canvas.width / 2, y: canvas.height / 2), store))
            }
        }
    }

    /// One line drawing of step 5 between two end dots in the tones of its ends.
    static func line(_ line: Line) -> CGImage? {
        let canvas = Metrics.Onboarding.lineCanvas
        return cached("line." + line.rawValue) {
            render(canvas) { scene, store in drawLine(line, canvas, scene, store) }
        }
    }

    private static func drawLine(_ line: Line, _ canvas: CGSize, _ scene: SKScene, _ store: TextureStore) {
        let end = Metrics.Onboarding.lineEnd
        let base = Metrics.Onboarding.lineBase
        let start = CGPoint(x: end * 2, y: base)
        let finish = CGPoint(x: canvas.width - end * 2, y: base)
        let edge = SampleSky.edge(of: line)
        let sprite = LineSprite(id: edge.id, texture: store.plain())
        let sender = SampleSky.tone(edge.from)
        sprite.show(SampleSky.drawing(edge, line), sender: sender, store: store)
        sprite.place(from: start, to: finish)
        if line == .talks { sprite.setSwell(position: 0.5, gain: LineMetrics.swellGain) }
        scene.addChild(sprite)
        for (point, id) in [(start, edge.from), (finish, edge.to)] {
            guard let sized = store.dot(radius: end, tone: SampleSky.tone(id)) else { continue }
            let dot = SKSpriteNode(texture: sized.texture, size: sized.size)
            dot.position = point
            dot.zPosition = 1
            scene.addChild(dot)
        }
    }

    /// The graph's own node sprite, showing the drawing at a point of the picture.
    private static func sprite(_ drawing: NodeDrawing, at point: CGPoint, _ store: TextureStore) -> NodeSprite {
        let sprite = NodeSprite(id: NodeID("onboarding/specimen"))
        sprite.show(drawing, store: store)
        sprite.position = point
        return sprite
    }

    /// How far the glow of a session of ring radius `radius` reaches from its center, so no picture cuts it.
    static func reach(_ radius: Double) -> Double {
        let geometry = SessionGeometry(ringRadius: radius)
        return geometry.glowRadius + Metrics.Onboarding.glowSigmas * geometry.glowBlur
    }

    private static func cached(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        if let hit = cache[key] { return hit }
        let made = make()
        cache[key] = made
        return made
    }

    /// Renders a clear scene of `size` points through an offscreen SpriteKit view, at the screen's scale.
    private static func render(_ size: CGSize, _ draw: (SKScene, TextureStore) -> Void) -> CGImage? {
        let scene = SKScene(size: size)
        scene.backgroundColor = .clear
        draw(scene, TextureStore(scale: scale))
        let view = SKView(frame: CGRect(origin: .zero, size: size))
        view.allowsTransparency = true
        return view.texture(from: scene, crop: CGRect(origin: .zero, size: size))?.cgImage()
    }
}

/// The sample World the lessons draw: the sessions and things of the boards.
@MainActor enum SampleSky {
    static let now = Date(timeIntervalSinceReferenceDate: 0)
    static let provider = ProviderID("onboarding")
    static let project = ProjectID("lantern")

    static let perf = NodeID("onboarding/web-perf")
    static let mark = NodeID("onboarding/mark")
    static let auth = NodeID("onboarding/auth-statechart")
    static let helper = NodeID("onboarding/helper")
    static let tests = NodeID("onboarding/pnpm-test")
    static let server = NodeID("onboarding/next-dev")
    static let linear = NodeID("onboarding/linear")
    static let spec = NodeID("onboarding/tech-spec")
    static let inbox = NodeID("onboarding/inbox-digest")
    static let old = NodeID("onboarding/old-session")

    static let world: World = {
        var world = World(at: now)
        for node in nodes { world.nodes[node.id] = node }
        world.colors = [perf: .sierra, mark: .sierra, auth: .blush, inbox: .alpine]
        return world
    }()

    static let looks: [NodeID: NodeLook] = [
        perf: .thinking, mark: .thinking, auth: .needsYou, inbox: .idle, old: .dormant, helper: .thinking,
        tests: .running, server: .listening, linear: .ready, spec: .settled,
    ]

    static var nodes: [Node] {
        [
            session(perf, "web-perf", Use(tokens: Metrics.Onboarding.lessonTokens, minutes: 4)),
            session(mark, "halo", Use(tokens: Metrics.Onboarding.markTokens, minutes: 0)),
            session(auth, "auth-statechart", Use(tokens: 400_000, minutes: 2)),
            session(inbox, "inbox-digest", Use(tokens: 300_000, minutes: 4)),
            session(old, "old-session", Use(tokens: 0, minutes: 0)),
            owned(helper, .subagent, "helper", facts: facts { $0.tokens = TokenCount(input: 900_000, output: 0); $0.context = 0.4 }),
            owned(tests, .process, "pnpm test", facts: Facts()),
            owned(server, .process, "next dev", facts: facts { $0.ports = [3000] }),
            Node(id: linear, kind: .connection, provider: provider, project: project, name: "linear", state: "", since: now,
                 facts: facts { $0.calls = 6 }),
            Node(id: spec, kind: .artifact, provider: provider, project: project, name: "tech-spec.md", state: "", since: now,
                 facts: facts { $0.path = "~/code/lantern/tech-spec.md" }),
        ]
    }

    /// The tokens a sample session used, and how long it has been in its state.
    struct Use {
        let tokens: Int
        let minutes: Double
    }

    static func session(_ id: NodeID, _ name: String, _ use: Use) -> Node {
        var node = Node(id: id, kind: .session, provider: provider, project: project, name: name, state: "",
                        since: now.addingTimeInterval(-use.minutes * 60))
        node.facts.tokens = TokenCount(input: use.tokens, output: 0)
        node.facts.context = Metrics.Onboarding.lessonContext
        node.facts.tasks = TaskProgress(done: 3, total: 7)
        node.facts.lines = LineChange(added: 128, removed: 40)
        node.facts.cost = Decimal(string: "1.84")
        return node
    }

    static func owned(_ id: NodeID, _ kind: NodeKind, _ name: String, facts: Facts) -> Node {
        Node(id: id, kind: kind, provider: provider, owner: perf, project: project, name: name, state: "", since: now, facts: facts)
    }

    static func facts(_ set: (inout Facts) -> Void) -> Facts {
        var facts = Facts()
        set(&facts)
        return facts
    }

    static func node(of shape: Specimens.Shape) -> NodeID {
        switch shape {
        case .subagent: helper
        case .process: tests
        case .server: server
        case .connection: linear
        case .file: spec
        }
    }

    static func edge(of line: Specimens.Line) -> Edge {
        var edge: Edge
        switch line {
        case .owns: edge = Edge(from: perf, to: tests, kind: .owns, last: now)
        case .uses: edge = Edge(from: perf, to: linear, kind: .uses, last: now)
        case .talks, .failed: edge = Edge(from: auth, to: perf, kind: .talks, last: now)
        }
        edge.volume = Metrics.Onboarding.lineVolume
        return edge
    }

    static var context: DrawingContext {
        var context = DrawingContext(world: world, now: now)
        context.activity = [perf: [0.3, 0.55, 0.9, 0.5, 1, 0.7, 0.45], mark: [0.4, 0.7, 1, 0.6, 0.85, 0.5, 0.3]]
        return context
    }

    static func drawing(_ id: NodeID, options: GraphOptions = GraphOptions()) -> NodeDrawing {
        guard let node = world.nodes[id] else { return NodeDrawing(shape: .session, radius: 0) }
        var context = context
        context.options = options
        return NodeDrawing.make(node, looks[id] ?? .idle, in: context)
    }

    static func drawing(_ edge: Edge, _ line: Specimens.Line) -> LineDrawing {
        LineDrawing.make(edge, line == .failed ? .refused : .steady, in: context)
    }

    /// The light tone of a node's finish, or the muted light of its owner's, for the end dots of a line.
    static func tone(_ id: NodeID) -> Tone {
        guard let node = world.nodes[id] else { return Tokens.Text.secondary }
        return context.tones(of: node)?.light ?? Tokens.Text.secondary
    }
}
