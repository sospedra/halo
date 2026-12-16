import Foundation
import HaloKit

/// What the layout needs to know of the text: the caption scale it reserves, the sizes of the text, and the project labels.
struct LayoutText {
    let scale: CGFloat
    let footprints: FootprintMaker
    let labels: [ProjectID: CGSize]
}

/// Builds what the layout needs from the World and the node drawings.
enum Topology {
    static func make(_ world: World, _ drawings: [NodeID: NodeDrawing], _ text: LayoutText) -> LayoutTopology {
        var topology = LayoutTopology()
        let ids = drawings.keys.sorted { order(world.nodes[$0], world.nodes[$1]) }
        topology.nodes = ids.compactMap { id in world.nodes[id].flatMap { node(for: $0, drawings[id], text) } }
        topology.links = world.edges.values.sorted { $0.id.raw < $1.id.raw }.compactMap { link(for: $0, drawings) }
        topology.projects = Array(Set(topology.nodes.compactMap(\.project))).sorted { $0.raw < $1.raw }
        topology.labels = text.labels.filter { topology.projects.contains($0.key) }
        return topology
    }

    /// Sessions first, so owners get their place before what they own. Then by ID, so the order is stable.
    static func order(_ a: Node?, _ b: Node?) -> Bool {
        let rankA = a?.owner == nil ? 0 : 1
        let rankB = b?.owner == nil ? 0 : 1
        if rankA != rankB { return rankA < rankB }
        return (a?.id.raw ?? "") < (b?.id.raw ?? "")
    }

    static func node(for node: Node, _ drawing: NodeDrawing?, _ text: LayoutText) -> LayoutNode? {
        guard let drawing, !drawing.isGone else { return nil }
        var layout = base(node, drawing)
        layout.owner = node.owner
        layout.cluster = node.project
        layout.resting = drawing.shape == .dormant
        layout.footprint = text.footprints.footprint(drawing, captionScale: text.scale).rounded(to: LayoutTuning.widthStep)
        return layout
    }

    /// Sessions collide at R + 28 and pull toward their project. Owned things barely collide: a wider radius would
    /// hold them past the R + 30 their link asks for, and the pair would drift. Their footprints keep them apart.
    private static func base(_ node: Node, _ drawing: NodeDrawing) -> LayoutNode {
        guard isAgent(node), node.owner == nil else {
            return LayoutNode(id: node.id, radius: LayoutTuning.ownedCollide, charge: LayoutMetrics.ownedChargeShare)
        }
        var layout = LayoutNode(id: node.id, radius: drawing.radius + LayoutMetrics.sessionClearance, charge: 1)
        layout.project = node.project
        return layout
    }

    static func isAgent(_ node: Node) -> Bool {
        node.kind == .session || node.kind == .teammate || node.kind == .subagent
    }

    /// Owned things hold near their owner: R + 44 for subagents, R + 30 for the rest. Sessions that talk link at 220, weakly.
    static func link(for edge: Edge, _ drawings: [NodeID: NodeDrawing]) -> LayoutLink? {
        guard let from = drawings[edge.from], let to = drawings[edge.to], !from.isGone, !to.isGone else { return nil }
        switch edge.kind {
        case .talks, .becomes:
            var link = LayoutLink(from: edge.from, to: edge.to, length: LayoutMetrics.talkLink)
            link.stiffness = LayoutMetrics.talkStiffness
            return link
        case .owns, .uses:
            let extra = to.shape == .subagent ? LayoutMetrics.subagentLink : LayoutMetrics.ownedLink
            return LayoutLink(from: edge.from, to: edge.to, length: from.radius + extra)
        }
    }

    /// Things a working session owns orbit it. With Reduce Motion nothing orbits.
    static func orbits(_ world: World, _ drawings: [NodeID: NodeDrawing], reduceMotion: Bool) -> [NodeID: NodeID] {
        guard !reduceMotion else { return [:] }
        var orbits: [NodeID: NodeID] = [:]
        for edge in world.edges.values where edge.kind == .owns && drawings[edge.from]?.dot == .working {
            guard let owned = drawings[edge.to], !owned.isGone else { continue }
            orbits[edge.to] = edge.from
        }
        return orbits
    }
}
