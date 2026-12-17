import Foundation
import HaloKit

/// How the graph moves. Still: each node takes a free place once and keeps it. Lively: forces move the nodes.
public enum LayoutMotion: String, Sendable, Hashable { case still, lively }

/// One node as the layout sees it.
public struct LayoutNode: Sendable, Hashable {
    public var id: NodeID
    /// The collide radius: R + 28 for a session, a point for an owned thing. Footprints keep owned things apart.
    public var radius: Double
    /// Sessions repel at full charge. Owned things at a share of it.
    public var charge: Double
    /// Set for sessions: the sessions of one project pull toward a shared centroid.
    public var project: ProjectID?
    /// Set for owned things: a new one starts beside its owner.
    public var owner: NodeID?
    /// The project whose box holds the node: every node of a project, sessions and what they own.
    public var cluster: ProjectID?
    /// A dormant session: it feels less of its project's pull, so it rests at the edge of the cluster.
    public var resting = false
    /// What the node covers, relative to its center. No other node's footprint overlaps it.
    public var footprint: Footprint?

    /// A node with no project and no owner. Set them after.
    public init(id: NodeID, radius: Double, charge: Double) {
        self.id = id
        self.radius = radius
        self.charge = charge
    }
}

/// A spring between two nodes.
public struct LayoutLink: Sendable, Hashable {
    public var from: NodeID
    public var to: NodeID
    public var length: Double
    public var stiffness = 1.0

    public init(from: NodeID, to: NodeID, length: Double) {
        self.from = from
        self.to = to
        self.length = length
    }
}

/// Everything the simulation needs. The scene builds it from the World and the drawings.
public struct LayoutTopology: Sendable, Hashable {
    public var nodes: [LayoutNode] = []
    public var links: [LayoutLink] = []
    /// Owned things that orbit their working owner, keyed by the owned node.
    public var orbits: [NodeID: NodeID] = [:]
    /// Projects in the order their seeds take on the sunflower.
    public var projects: [ProjectID] = []
    /// The size of each project's label. It sits above the project's sessions, and the project's box holds it.
    public var labels: [ProjectID: CGSize] = [:]
    public var motion = LayoutMotion.lively

    public init() {}
}

/// What changed in the graph since the layout last heard of it. The layout's cost follows this, not the graph.
public struct LayoutChange: Sendable {
    /// Nodes that are new or differ.
    public var nodes: [LayoutNode] = []
    public var removed: [NodeID] = []
    /// Links that are new or differ, by their edge.
    public var links: [EdgeID: LayoutLink] = [:]
    public var removedLinks: [EdgeID] = []
    /// Every label, when one changed.
    public var labels: [ProjectID: CGSize]?
    public var motion: LayoutMotion?

    public init() {}

    public var isEmpty: Bool {
        nodes.isEmpty && removed.isEmpty && links.isEmpty && removedLinks.isEmpty && labels == nil && motion == nil
    }
}

/// The positions of one tick, as one contiguous buffer of SIMD2<Float>, indexed like `ids`.
public struct LayoutFrame: Sendable {
    public var version = 0
    public var ids: [NodeID] = []
    public var points: [SIMD2<Float>] = []
    /// The simulation sleeps: nothing moves until the next change.
    public var asleep = true
    /// The forces still move things. When they stop, only orbits turn.
    public var cooling = false
    /// In still motion, where each project's label stands: the middle of its bottom edge. A label keeps its
    /// place until a session joins its project. In lively motion the scene puts each label over its sessions.
    public var labels: [ProjectID: SIMD2<Float>] = [:]

    public init() {}

    /// The position of a node, or nil before its first tick.
    public func point(of id: NodeID) -> SIMD2<Float>? {
        guard let index = ids.firstIndex(of: id) else { return nil }
        return points[index]
    }
}

/// The latest frame, shared between the simulation task and the scene. Reading it never waits on a tick.
final class LayoutBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var frame = LayoutFrame()

    func read() -> LayoutFrame { lock.withLock { frame } }
    func write(_ next: LayoutFrame) { lock.withLock { frame = next } }
}
