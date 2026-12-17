import Foundation
import AppKit
import HaloKit

/// The settings and system preferences the graph draws with.
public struct GraphOptions: Sendable, Equatable {
    /// When caption line 2 shows.
    public enum SecondLine: Sendable, Equatable { case always, hover, never }

    /// No orbit, no breathing, no travelling swell, no turning spectrum. Fades replace springs.
    public var reduceMotion = false
    public var secondLine = SecondLine.hover
    /// The Text size setting: 1.0, 1.15 or 1.3.
    public var textSize: CGFloat = 1
    /// Names curve under the ring, or sit straight under the node.
    public var curvedNames = false
    /// The Show state with symbols setting. Differentiate Without Color forces the symbols on.
    public var stateSymbols = true
    public var differentiateWithoutColor = false
    /// Reduce Transparency: a flat sky with no color fields.
    public var reduceTransparency = false
    /// Increase Contrast: white text, lines 1.5 times their width, a flat sky in sky.base.
    public var increaseContrast = false
    /// Background "plain": a flat sky with no color fields.
    public var plainSky = false
    /// The Glow slider, 0...1. Its default draws the glow opacities of § Session node.
    public var glow = GraphSettings.glowDefault
    /// Line weight shows traffic. Off, every line draws at the width of no traffic.
    public var lineWeight = true
    /// Show cost per session, the cost it shows, and its currency symbol.
    public var showCost = true
    public var costFor = CostScope.today
    public var currency = "$"
    /// Count down on the ring of looping sessions.
    public var countdown = true
    /// Still: a node takes a free place once and keeps it. Lively: forces move the nodes and owned things orbit.
    public var motion = LayoutMotion.still
    /// What Sessions shows on the graph.
    public var shown = GraphFilter()
    /// The frame rate and the counts of nodes and draws over the graph.
    public var performanceOverlay = false

    public init() {}

    /// The options of the system settings of this Mac.
    @MainActor public static var system: GraphOptions {
        GraphOptions().following(SystemDisplay.current())
    }
}

/// Everything a node drawing reads besides the node itself.
public struct DrawingContext: Sendable {
    public var world: World
    /// The display time: World.at plus the wall time since it arrived.
    public var now: Date
    public var options = GraphOptions()
    public var zoom: CGFloat = 1
    public var hovered: NodeID?
    public var focused: NodeID?
    /// The project filter: nodes and lines of every other project dim.
    public var filter: ProjectID?
    /// Projects whose label shows the one branch of all their sessions.
    public var labelledBranches: Set<ProjectID> = []
    /// Bars of activity per node, 0...1 each, oldest first.
    public var activity: [NodeID: [Double]] = [:]
    /// The cost of each session at the start of today, for Cost for "today".
    public var costBaseline: [NodeID: Decimal] = [:]
    /// The looks of the nodes, to tell whether the session that owns a thing is on the graph.
    public var looks: any LookSource = ChartLooks()

    public init(world: World, now: Date) {
        self.world = world
        self.now = now
    }

    func attends(_ id: NodeID) -> Bool { hovered == id || focused == id }

    /// The node stays off the graph: the Sessions settings keep it off, a person hid it,
    /// or the session that owns it is off the graph.
    func hides(_ node: Node, _ look: NodeLook) -> Bool {
        if isOff(node, look) { return true }
        guard node.owner != nil, let id = owningSession(of: node), let session = world.nodes[id] else { return false }
        let sessionLook = looks.look(of: session)
        return sessionLook == .gone || isOff(session, sessionLook)
    }

    private func isOff(_ node: Node, _ look: NodeLook) -> Bool {
        options.shown.hides(node, look, now: now) || GraphFilter.isHidden(node, in: world)
    }

    /// A node dims while the filter shows another project.
    func dims(_ node: Node) -> Bool {
        guard let filter else { return false }
        return node.project != filter
    }

    /// A line dims when both its ends dim.
    func dims(_ edge: Edge) -> Bool {
        guard filter != nil, let from = world.nodes[edge.from], let to = world.nodes[edge.to] else { return false }
        return dims(from) && dims(to)
    }

    /// The finish of a session or teammate, or the muted pair of the session that owns the node.
    func tones(of node: Node) -> FinishTones? {
        switch node.kind {
        case .session, .teammate: return finish(of: node.id).tones
        case .connection, .artifact: return nil
        case .subagent, .process: return owningSession(of: node).map { finish(of: $0).tones.muted }
        }
    }

    /// The tones of the session at the top of the owner chain, for a line that leaves an owned thing.
    func ownerTones(of id: NodeID) -> FinishTones? {
        guard let node = world.nodes[id] else { return nil }
        guard let session = owningSession(of: node) ?? sessionID(node) else { return nil }
        return finish(of: session).tones
    }

    private func sessionID(_ node: Node) -> NodeID? {
        node.kind == .session || node.kind == .teammate ? node.id : nil
    }

    private func owningSession(of node: Node) -> NodeID? {
        var current = node.owner
        for _ in 0..<4 {
            guard let id = current, let owner = world.nodes[id] else { return current }
            if owner.kind == .session || owner.kind == .teammate { return id }
            current = owner.owner
        }
        return current
    }

    private func finish(of id: NodeID) -> Finish {
        world.colors[id] ?? Finish.allCases[Int(StableHash.of(id.raw) % UInt64(Finish.allCases.count))]
    }
}

/// FNV-1a. Swift's own hash changes on every launch, and the layout must not.
enum StableHash {
    static func of(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }
}
