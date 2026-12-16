import Foundation
import HaloKit

/// One node as the layout sees it.
public struct LayoutNode: Sendable, Hashable {
    public var id: NodeID
    /// The collide radius: R + 28 for a session, the drawn size plus a margin for the rest.
    public var radius: Double
    /// Sessions repel at full charge. Owned things at a share of it.
    public var charge: Double
    /// Set for sessions: the sessions of one project pull toward a shared centroid.
    public var project: ProjectID?
    /// Set for owned things: a new one starts beside its owner.
    public var owner: NodeID?
    /// The box of the text under a session, relative to its center. Other nodes keep out of it.
    public var captions: CGRect?

    public init(id: NodeID, radius: Double, charge: Double, project: ProjectID? = nil, owner: NodeID? = nil) {
        self.id = id
        self.radius = radius
        self.charge = charge
        self.project = project
        self.owner = owner
    }
}

/// A spring between two nodes.
public struct LayoutLink: Sendable, Hashable {
    public var from: NodeID
    public var to: NodeID
    public var length: Double
    public var stiffness: Double

    public init(from: NodeID, to: NodeID, length: Double, stiffness: Double = 1) {
        self.from = from
        self.to = to
        self.length = length
        self.stiffness = stiffness
    }
}

/// Everything the simulation needs. The scene builds it from the World and the drawings.
public struct LayoutTopology: Sendable, Hashable {
    public var nodes: [LayoutNode] = []
    public var links: [LayoutLink] = []
    /// Owned things that orbit their working owner, keyed by the owned node.
    public var orbits: [NodeID: NodeID] = [:]
    /// Projects in the order their seeds take on the circle.
    public var projects: [ProjectID] = []

    public init() {}
}

/// The positions of one tick, as one contiguous buffer of SIMD2<Float>, indexed like `ids`.
public struct LayoutFrame: Sendable {
    public var version = 0
    public var ids: [NodeID] = []
    public var points: [SIMD2<Float>] = []
    /// The simulation sleeps: nothing moves until the next change.
    public var asleep = true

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
