import ForceSimulation
import Foundation
import HaloKit

/// One Grape simulation with Halo's forces, the orbit and the pins. It is not thread safe:
/// one owner at a time drives it, the background task or a test.
final class LayoutModel {
    private(set) var ids: [NodeID] = []
    private var index: [NodeID: Int] = [:]
    private var simulation: Simulation2D<HaloForces>?
    private var buffers: KineticBuffers?
    private var orbits: [(owned: Int, owner: Int)] = []
    private var pins: [NodeID: Vector] = [:]
    private var version = 0
    private var dragging = false

    var awake: Bool { cooling || !orbits.isEmpty || dragging }

    /// The forces still move things: alpha is above its minimum.
    var cooling: Bool {
        guard let simulation else { return false }
        return simulation.kinetics.alpha >= LayoutMetrics.alphaMin
    }

    /// Rebuilds the simulation for a new topology. Known nodes keep their place. New ones start by their owner or project.
    func load(_ topology: LayoutTopology) {
        let previous = positions()
        let first = simulation == nil
        let alpha = simulation?.kinetics.alpha ?? 1
        ids = topology.nodes.map(\.id)
        index = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let start = Seeds(topology: topology, known: previous).positions()
        build(topology, start: ids.map { start[$0] ?? .zero }, alpha: first ? 1 : max(alpha, LayoutMetrics.reheat))
        orbit(topology.orbits.isEmpty ? orbiting : topology.orbits)
        version += 1
    }

    private var orbiting: [NodeID: NodeID] = [:]

    /// Sets which owned things orbit which owner. It needs no rebuild and no reheat.
    func orbit(_ next: [NodeID: NodeID]) {
        orbiting = next
        orbits = next.compactMap { owned, owner in
            guard let a = index[owned], let b = index[owner] else { return nil }
            return (a, b)
        }.sorted { $0.owned < $1.owned }
        version += 1
    }

    private func build(_ topology: LayoutTopology, start: [Vector], alpha: Double) {
        let links = LinkTable(topology.links, index: index)
        let forces = HaloForces(
            link: Kinetics2D.LinkForce(stiffness: links.stiffness, originalLength: links.length),
            charge: Kinetics2D.ManyBodyForce(strength: LayoutMetrics.ownedCharge),
            collide: Kinetics2D.CollideForce(radius: .varied(Self.table(topology.nodes.map(\.radius)))),
            cluster: ClusterForce(groups: groups(topology), pull: LayoutMetrics.projectPull, gravity: LayoutMetrics.centerPull),
            captions: CaptionForce(blocks: blocks(topology))
        )
        let fixation = ids.map { pins[$0] }
        let made = Simulation(
            nodeCount: ids.count, links: links.edges, forceField: forces, initialAlpha: alpha,
            alphaMin: LayoutMetrics.alphaMin, alphaDecay: LayoutMetrics.alphaDecay,
            position: start, fixation: fixation
        )
        simulation = made
        buffers = KineticBuffers(made.kinetics)
    }

    private static func table(_ values: [Double]) -> (Int) -> Double {
        { values.indices.contains($0) ? values[$0] : 1 }
    }

    /// One caption block per session: every other node keeps out of it.
    private func blocks(_ topology: LayoutTopology) -> [CaptionBlock] {
        topology.nodes.compactMap { node in
            guard let box = node.captions, let owner = index[node.id] else { return nil }
            let others = topology.nodes.filter { $0.id != node.id }
            return CaptionBlock(owner: owner, box: box, others: others.compactMap(body))
        }
    }

    /// A node's index and the radius of what it draws: the collide radius less the clearance for a session.
    private func body(_ node: LayoutNode) -> (index: Int, radius: Double)? {
        guard let at = index[node.id] else { return nil }
        return (at, node.project == nil ? node.radius : node.radius - LayoutMetrics.sessionClearance)
    }

    private func groups(_ topology: LayoutTopology) -> [[Int]] {
        var groups: [ProjectID: [Int]] = [:]
        for node in topology.nodes {
            guard let project = node.project, let at = index[node.id] else { continue }
            groups[project, default: []].append(at)
        }
        return topology.projects.compactMap { groups[$0] }
    }

    /// One tick: the forces while alpha is above its minimum, then the orbit.
    func step() {
        guard let simulation, let buffers else { return }
        simulation.tick()
        let angle = Motion.orbitSpeed / LayoutMetrics.ticksPerSecond
        for orbit in orbits where buffers.fixation[orbit.owned] == nil {
            let center = buffers.position[orbit.owner]
            buffers.position[orbit.owned] = center + Self.rotate(buffers.position[orbit.owned] - center, by: angle)
        }
        version += 1
    }

    static func rotate(_ vector: Vector, by angle: Double) -> Vector {
        Vector(vector.x * cos(angle) - vector.y * sin(angle), vector.x * sin(angle) + vector.y * cos(angle))
    }

    /// Pins a node where it is dropped, and wakes the graph around it.
    func pin(_ id: NodeID, at point: Vector, dragging: Bool) {
        pins[id] = point
        self.dragging = dragging
        guard let at = index[id], let buffers else { return }
        buffers.fixation[at] = point
        buffers.position[at] = point
        reheat()
    }

    func free(_ id: NodeID) {
        pins[id] = nil
        guard let at = index[id], let buffers else { return }
        buffers.fixation[at] = nil
        reheat()
    }

    func isPinned(_ id: NodeID) -> Bool { pins[id] != nil }

    private func reheat() {
        version += 1
        guard let simulation else { return }
        simulation.kinetics.alpha = max(simulation.kinetics.alpha, LayoutMetrics.reheat)
    }

    func positions() -> [NodeID: Vector] {
        guard let buffers else { return [:] }
        return Dictionary(ids.enumerated().map { ($1, buffers.position[$0]) }, uniquingKeysWith: { first, _ in first })
    }

    func frame() -> LayoutFrame {
        var frame = LayoutFrame()
        frame.version = version
        frame.ids = ids
        frame.asleep = !awake
        guard let buffers else { return frame }
        frame.points = ids.indices.map { SIMD2<Float>(buffers.position[$0]) }
        return frame
    }
}

/// A link of Grape, by node index.
typealias SimEdge = ForceSimulation.EdgeID<Int>

/// The links of a simulation, by the index pair Grape keys them on.
struct LinkTable {
    var edges: [SimEdge] = []
    var lengths: [SimEdge: Double] = [:]
    var stiffnesses: [SimEdge: Double] = [:]

    init(_ links: [LayoutLink], index: [NodeID: Int]) {
        for link in links {
            guard let from = index[link.from], let to = index[link.to], from != to else { continue }
            let edge = SimEdge(from, to)
            guard lengths[edge] == nil, lengths[SimEdge(to, from)] == nil else { continue }
            edges.append(edge)
            lengths[edge] = link.length
            stiffnesses[edge] = link.stiffness
        }
    }

    var length: Kinetics2D.LinkLength {
        let lengths = lengths
        return .varied { edge, _ in lengths[edge] ?? LayoutMetrics.ownedLink }
    }

    /// As in d3: one over the smaller degree of the two ends, times the link's own stiffness.
    var stiffness: Kinetics2D.LinkStiffness {
        let stiffnesses = stiffnesses
        return .varied { edge, lookup in
            let degree = min(lookup.count[edge.source, default: 1], lookup.count[edge.target, default: 1])
            return (stiffnesses[edge] ?? 1) / Double(max(degree, 1))
        }
    }
}

/// Where new nodes start: beside their owner, near their project's sessions, or on the project's seat of a circle.
struct Seeds {
    let topology: LayoutTopology
    let known: [NodeID: Vector]

    func positions() -> [NodeID: Vector] {
        let present = Set(topology.nodes.map(\.id))
        var placed = known.filter { present.contains($0.key) }
        for node in topology.nodes where placed[node.id] == nil && node.owner == nil {
            placed[node.id] = session(node, placed)
        }
        for _ in 0..<3 {
            for node in topology.nodes where placed[node.id] == nil {
                guard let owner = node.owner, let center = placed[owner] else { continue }
                placed[node.id] = center + jitter(node.id, LayoutMetrics.subagentLink)
            }
        }
        for node in topology.nodes where placed[node.id] == nil { placed[node.id] = jitter(node.id, LayoutMetrics.seedRadius) }
        return placed
    }

    private func session(_ node: LayoutNode, _ placed: [NodeID: Vector]) -> Vector {
        let peers = topology.nodes.filter { $0.project == node.project && $0.id != node.id }.compactMap { placed[$0.id] }
        if !peers.isEmpty { return peers.reduce(.zero, +) / Double(peers.count) + jitter(node.id, LayoutMetrics.subagentLink) }
        return anchor(node.project) + jitter(node.id, LayoutMetrics.ownedLink)
    }

    /// Each project takes a seat on a circle, in the order of `topology.projects`.
    private func anchor(_ project: ProjectID?) -> Vector {
        guard let project, let seat = topology.projects.firstIndex(of: project) else { return .zero }
        let angle = 2 * Double.pi * Double(seat) / Double(max(topology.projects.count, 1)) + .pi / 4
        return Vector(cos(angle) * LayoutMetrics.aspect, sin(angle)) * LayoutMetrics.seedRadius
    }

    /// A fixed offset of a given length, with an angle from the node's ID.
    private func jitter(_ id: NodeID, _ length: Double) -> Vector {
        let angle = Double(StableHash.of(id.raw) % 6_283) / 1_000
        return Vector(cos(angle), sin(angle)) * length
    }
}
