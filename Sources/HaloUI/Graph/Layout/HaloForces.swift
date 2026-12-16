import ForceSimulation
import Foundation

typealias Vector = SIMD2<Double>

/// The buffers of a Grape simulation. Grape 1.1.0 keeps them package-internal, so Halo reaches them once
/// through reflection and then reads and writes them through their public pointers.
struct KineticBuffers {
    let position: UnsafeArray<Vector>
    let velocity: UnsafeArray<Vector>
    let fixation: UnsafeArray<Vector?>

    init?(_ kinetics: Kinetics2D) {
        var found: [String: Any] = [:]
        for child in Mirror(reflecting: kinetics).children {
            if let label = child.label { found[label] = child.value }
        }
        guard
            let position = found["position"] as? UnsafeArray<Vector>,
            let velocity = found["velocity"] as? UnsafeArray<Vector>,
            let fixation = found["fixation"] as? UnsafeArray<Vector?>
        else { return nil }
        self.position = position
        self.velocity = velocity
        self.fixation = fixation
    }
}

/// Sessions repel each other with a many-body force of strength -400, as in d3: on velocity, falling with distance.
/// The sessions of one project pull toward their centroid. The whole graph pulls weakly toward the origin.
/// Grape's own many-body force divides by each node's mass and moves positions, so it keeps the light,
/// even repulsion among all nodes, and this force carries the strong one between sessions.
struct ClusterForce: ForceProtocol {
    typealias Vector = SIMD2<Double>

    /// The indices of the sessions of each project.
    let groups: [[Int]]
    /// The indices of every session.
    var sessions: [Int] { groups.flatMap { $0 } }
    let pull: Double
    let gravity: Double
    private var buffers: KineticBuffers?

    init(groups: [[Int]], pull: Double, gravity: Double) {
        self.groups = groups
        self.pull = pull
        self.gravity = gravity
    }

    func apply(to kinetics: inout Kinetics2D) {
        guard let buffers else { return }
        let alpha = kinetics.alpha
        repel(sessions, buffers, alpha)
        for group in groups where !group.isEmpty {
            pullTogether(group, buffers, alpha)
        }
    }

    private func repel(_ members: [Int], _ buffers: KineticBuffers, _ alpha: Double) {
        let strength = LayoutMetrics.sessionCharge * alpha
        for (offset, a) in members.enumerated() {
            for b in members[(offset + 1)...] {
                let delta = buffers.position[b] - buffers.position[a]
                let squared = max((delta * delta).sum(), 1)
                let push = delta * (strength / squared)
                buffers.velocity[b] -= push
                buffers.velocity[a] += push
            }
        }
    }

    private func pullTogether(_ group: [Int], _ buffers: KineticBuffers, _ alpha: Double) {
        var centroid = Vector.zero
        for index in group { centroid += buffers.position[index] }
        centroid /= Double(group.count)
        for index in group {
            let position = buffers.position[index]
            let toCenter = Vector(-position.x, -position.y * LayoutMetrics.aspect)
            buffers.velocity[index] += (centroid - position) * pull * alpha + toCenter * gravity * alpha
        }
    }

    mutating func bindKinetics(_ kinetics: Kinetics2D) { buffers = KineticBuffers(kinetics) }
    func dispose() {}
}

/// The text under a session, and the nodes that keep out of it.
struct CaptionBlock {
    let owner: Int
    let box: CGRect
    let others: [(index: Int, radius: Double)]
}

/// Keeps nodes out of the captions under each session, so the collide force at R + 28 can stay as the spec gives it.
/// A node inside a caption box moves sideways, toward the nearer edge.
struct CaptionForce: ForceProtocol {
    typealias Vector = SIMD2<Double>

    let blocks: [CaptionBlock]
    private var buffers: KineticBuffers?

    init(blocks: [CaptionBlock]) { self.blocks = blocks }

    func apply(to kinetics: inout Kinetics2D) {
        guard let buffers else { return }
        for block in blocks { clear(block, buffers) }
    }

    private func clear(_ block: CaptionBlock, _ buffers: KineticBuffers) {
        let center = buffers.position[block.owner]
        for other in block.others {
            let offset = buffers.position[other.index] - center
            let inside = offset.y < block.box.maxY + other.radius && offset.y > block.box.minY - other.radius
            let reach = Double(block.box.width) / 2 + other.radius
            guard inside, abs(offset.x) < reach else { continue }
            let side: Double = offset.x < 0 ? -1 : 1
            buffers.velocity[other.index].x += side * (reach - abs(offset.x)) * LayoutMetrics.captionPush
        }
    }

    mutating func bindKinetics(_ kinetics: Kinetics2D) { buffers = KineticBuffers(kinetics) }
    func dispose() {}
}

/// Every force of the layout, applied in order on each tick.
struct HaloForces: ForceProtocol {
    typealias Vector = SIMD2<Double>

    var link: Kinetics2D.LinkForce
    var charge: Kinetics2D.ManyBodyForce
    var collide: Kinetics2D.CollideForce
    var cluster: ClusterForce
    var captions: CaptionForce

    func apply(to kinetics: inout Kinetics2D) {
        link.apply(to: &kinetics)
        charge.apply(to: &kinetics)
        cluster.apply(to: &kinetics)
        captions.apply(to: &kinetics)
        collide.apply(to: &kinetics)
    }

    mutating func bindKinetics(_ kinetics: Kinetics2D) {
        link.bindKinetics(kinetics)
        charge.bindKinetics(kinetics)
        collide.bindKinetics(kinetics)
        cluster.bindKinetics(kinetics)
        captions.bindKinetics(kinetics)
    }

    func dispose() {
        link.dispose()
        charge.dispose()
        collide.dispose()
    }
}
