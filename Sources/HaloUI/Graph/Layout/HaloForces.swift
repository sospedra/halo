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

/// One session as the cluster force sees it: its node, its project's group, and whether it is dormant.
struct ClusterMember {
    let index: Int
    let group: Int
    let resting: Bool

    /// A dormant session feels a share of the pull and carries a share of the charge.
    var pull: Double { resting ? LayoutTuning.restingPull : 1 }
    var charge: Double { resting ? LayoutTuning.restingCharge : 1 }
}

/// Sessions repel each other with a many-body force of strength -400, as in d3: on velocity, falling with distance,
/// up to a range, as d3's distanceMax. Dormant sessions carry a share of the charge. Sessions of different projects repel at a share of it: the overlap resolver keeps projects apart by their boxes,
/// so far charge only spreads them. The sessions of one project pull toward their centroid, dormant ones less,
/// and the whole graph pulls weakly toward the origin. Grape's own many-body force divides by each node's mass
/// and moves positions, so it keeps the light, even repulsion among all nodes, and this force carries the strong one.
struct ClusterForce: ForceProtocol {
    typealias Vector = SIMD2<Double>

    let members: [ClusterMember]
    let groups: Int
    let pull: Double
    let gravity: Double
    private var buffers: KineticBuffers?

    init(members: [ClusterMember], groups: Int, pull: Double, gravity: Double) {
        self.members = members
        self.groups = groups
        self.pull = pull
        self.gravity = gravity
    }

    func apply(to kinetics: inout Kinetics2D) {
        guard let buffers else { return }
        let alpha = kinetics.alpha
        repel(buffers, alpha)
        pullTogether(buffers, alpha)
    }

    private func repel(_ buffers: KineticBuffers, _ alpha: Double) {
        let strength = LayoutMetrics.sessionCharge * alpha
        let range = LayoutTuning.chargeRange * LayoutTuning.chargeRange
        for (offset, a) in members.enumerated() {
            for b in members[(offset + 1)...] {
                let delta = buffers.position[b.index] - buffers.position[a.index]
                let squared = max((delta * delta).sum(), 1)
                guard squared < range else { continue }
                let share = (a.group == b.group ? 1 : LayoutTuning.crossProjectCharge) * a.charge * b.charge
                let push = delta * (strength * share / squared)
                buffers.velocity[b.index] -= push
                buffers.velocity[a.index] += push
            }
        }
    }

    /// A live session pulls toward the centroid of its project, a dormant one toward the live core, so the dormant
    /// ones ring the live ones. The gravity moves a whole project toward the origin by its centroid,
    /// so it never leans a cluster's dormant sessions to the side that faces the middle.
    private func pullTogether(_ buffers: KineticBuffers, _ alpha: Double) {
        let centers = centroids(buffers)
        for member in members {
            let position = buffers.position[member.index]
            let whole = centers.all[member.group]
            let toCenter = Vector(-whole.x, -whole.y * LayoutMetrics.aspect)
            let target = member.resting ? centers.core[member.group] : whole
            let toGroup = (target - position) * pull * member.pull
            buffers.velocity[member.index] += (toGroup + toCenter * gravity) * alpha
        }
    }

    /// The core of each project: the centroid of its live sessions, or of all of them when every one is dormant.
    /// Dormant sessions pull toward the live core, so they ring it. And the centroid of all its sessions.
    private func centroids(_ buffers: KineticBuffers) -> (core: [Vector], all: [Vector]) {
        var live = [Vector](repeating: .zero, count: groups)
        var liveCounts = [Double](repeating: 0, count: groups)
        var all = [Vector](repeating: .zero, count: groups)
        var counts = [Double](repeating: 0, count: groups)
        for member in members {
            let position = buffers.position[member.index]
            all[member.group] += position
            counts[member.group] += 1
            guard !member.resting else { continue }
            live[member.group] += position
            liveCounts[member.group] += 1
        }
        let whole = all.indices.map { counts[$0] > 0 ? all[$0] / counts[$0] : .zero }
        let core = whole.indices.map { liveCounts[$0] > 0 ? live[$0] / liveCounts[$0] : whole[$0] }
        return (core, whole)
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

    func apply(to kinetics: inout Kinetics2D) {
        link.apply(to: &kinetics)
        charge.apply(to: &kinetics)
        cluster.apply(to: &kinetics)
        collide.apply(to: &kinetics)
    }

    mutating func bindKinetics(_ kinetics: Kinetics2D) {
        link.bindKinetics(kinetics)
        charge.bindKinetics(kinetics)
        collide.bindKinetics(kinetics)
        cluster.bindKinetics(kinetics)
    }

    func dispose() {
        link.dispose()
        charge.dispose()
        collide.dispose()
    }
}
