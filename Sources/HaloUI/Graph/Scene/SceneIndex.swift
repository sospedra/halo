import Foundation
import HaloKit

/// What the scene keeps beside the World, so one patch costs what it touches: the lines at each node,
/// the things each node owns, and the sessions, whose drawings read the clock.
struct SceneIndex {
    private(set) var lines: [NodeID: Set<EdgeID>] = [:]
    private(set) var owned: [NodeID: Set<NodeID>] = [:]
    private(set) var agents: Set<NodeID> = []
    private var owners: [NodeID: NodeID] = [:]
    private var ends: [EdgeID: (from: NodeID, to: NodeID)] = [:]

    init() {}

    init(_ world: World) {
        for node in world.nodes.values { note(node) }
        for edge in world.edges.values { note(edge) }
    }

    mutating func note(_ node: Node) {
        if node.kind == .session || node.kind == .teammate { agents.insert(node.id) }
        guard owners[node.id] != node.owner else { return }
        if let old = owners[node.id] { owned[old]?.remove(node.id) }
        owners[node.id] = node.owner
        if let owner = node.owner { owned[owner, default: []].insert(node.id) }
    }

    mutating func drop(node id: NodeID) {
        agents.remove(id)
        if let old = owners.removeValue(forKey: id) { owned[old]?.remove(id) }
    }

    mutating func note(_ edge: Edge) {
        guard ends[edge.id] == nil else { return }
        ends[edge.id] = (edge.from, edge.to)
        lines[edge.from, default: []].insert(edge.id)
        lines[edge.to, default: []].insert(edge.id)
    }

    mutating func drop(edge id: EdgeID) {
        guard let pair = ends.removeValue(forKey: id) else { return }
        lines[pair.from]?.remove(id)
        lines[pair.to]?.remove(id)
    }

    /// Everything a node owns, with what those own in turn.
    func family(of id: NodeID) -> [NodeID] {
        var found: [NodeID] = []
        var next = [id]
        for _ in 0..<LayoutTuning.stillDepth where !next.isEmpty {
            next = next.flatMap { owned[$0] ?? [] }
            found += next
        }
        return found
    }
}

/// The label of each project with a session on the graph, kept as sessions come, change and go.
@MainActor struct LabelBook {
    private(set) var labels: [ProjectID: ProjectLabelLayer.Label] = [:]
    private var seats: [NodeID: ProjectID] = [:]
    private var members: [ProjectID: Set<NodeID>] = [:]

    func seat(of id: NodeID) -> ProjectID? { seats[id] }

    /// Seats a session under its project's label, or takes it away with nil.
    mutating func seat(_ id: NodeID, in project: ProjectID?) {
        guard seats[id] != project else { return }
        if let old = seats[id] { members[old]?.remove(id) }
        seats[id] = project
        if let project { members[project, default: []].insert(id) }
    }

    /// Builds the label of a project again from its sessions. True when it changed.
    mutating func rebuild(_ project: ProjectID, _ world: World) -> Bool {
        let sessions = (members[project] ?? []).compactMap { world.nodes[$0] }.sorted { $0.id.raw < $1.id.raw }
        let next = sessions.isEmpty ? nil : ProjectLabelLayer.Label(
            project: project, lines: ProjectLabelLayer.lines(project, sessions), members: sessions.map(\.id)
        )
        guard next != labels[project] else { return false }
        labels[project] = next
        return true
    }

    /// The labels in the order of their projects.
    var sorted: [ProjectLabelLayer.Label] { labels.values.sorted { $0.project.raw < $1.project.raw } }

    /// The projects whose label shows the one branch of all their sessions.
    var branched: Set<ProjectID> { Set(labels.values.filter { $0.lines.count > 1 }.map(\.project)) }
}

/// What the scene did so far: the work a test or a probe counts to tell that a patch cost what it touched.
public struct SceneWork: Sendable, Equatable {
    /// Times the scene brought its sprites in line with the World.
    public var passes = 0
    /// Node drawings made.
    public var drawings = 0
    /// Lines brought in line with their edge.
    public var lines = 0
    /// Changes sent to the layout.
    public var layouts = 0
    /// Times every label and caption took its scale and place.
    public var textPasses = 0
    /// Textures drawn again sharp.
    public var sharpened = 0

    public init() {}
}

/// What waits for the next frame: the nodes and lines to draw again.
struct SceneDebt {
    var nodes: Set<NodeID> = []
    var edges: Set<EdgeID> = []
    /// Every node and line: a new World, new options, a zoom past a caption mark.
    var everything = false
    /// The time of each line's last traffic before the patches of this frame, to tell a new tool call.
    var before: [EdgeID: Date] = [:]
    /// The nodes may draw over several frames, the nearest to the middle of the window first: a zoom past a
    /// caption mark draws every node again, and no frame has room for all of them.
    var inTurns = false
    /// A patch came while no window showed the scene. What it brought shows at once, with no fade and no swell.
    var unseen = false

    var isEmpty: Bool { !everything && nodes.isEmpty && edges.isEmpty }
    /// The pass may stop at its deadline and leave nodes for the next frame.
    var drawsInTurns: Bool { inTurns && !everything }
}
