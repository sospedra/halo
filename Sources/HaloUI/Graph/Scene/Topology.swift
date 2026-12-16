import Foundation
import HaloKit

/// Builds what the layout needs from the World and the node drawings.
enum Topology {
    static func make(_ world: World, _ drawings: [NodeID: NodeDrawing]) -> LayoutTopology {
        var topology = LayoutTopology()
        let ids = drawings.keys.sorted { order(world.nodes[$0], world.nodes[$1]) }
        topology.nodes = ids.compactMap { id in world.nodes[id].flatMap { node(for: $0, drawings[id]) } }
        topology.links = world.edges.values.sorted { $0.id.raw < $1.id.raw }.compactMap { link(for: $0, drawings) }
        topology.projects = Array(Set(topology.nodes.compactMap(\.project))).sorted { $0.raw < $1.raw }
        return topology
    }

    /// Sessions first, so owners get their place before what they own. Then by ID, so the order is stable.
    static func order(_ a: Node?, _ b: Node?) -> Bool {
        let rankA = a?.owner == nil ? 0 : 1
        let rankB = b?.owner == nil ? 0 : 1
        if rankA != rankB { return rankA < rankB }
        return (a?.id.raw ?? "") < (b?.id.raw ?? "")
    }

    static func node(for node: Node, _ drawing: NodeDrawing?) -> LayoutNode? {
        guard let drawing, !drawing.isGone else { return nil }
        guard isAgent(node) else {
            var owned = LayoutNode(id: node.id, radius: drawing.hitRadius + ShapeDetail.ownedClearance, charge: LayoutMetrics.ownedChargeShare)
            owned.owner = node.owner
            return owned
        }
        let session = node.owner == nil
        var layout = LayoutNode(
            id: node.id,
            radius: drawing.radius + (session ? LayoutMetrics.sessionClearance : ShapeDetail.ownedClearance),
            charge: session ? 1 : LayoutMetrics.ownedChargeShare
        )
        layout.project = session ? node.project : nil
        layout.owner = node.owner
        if session { layout.captions = captionBox(drawing) }
        return layout
    }

    /// The text under a session: the curved name, then each caption line, as wide as the widest.
    static func captionBox(_ drawing: NodeDrawing) -> CGRect? {
        guard !drawing.captions.isEmpty else { return nil }
        let widths = drawing.captions.map { TextRaster.measure($0.text, style: $0.style).width }
        let lines = CGFloat(drawing.captions.count) * (TypeScale.caption + TypeScale.captionLeading + 2)
        let top = CGFloat(drawing.radius)
        let bottom = CGFloat(drawing.nameRadius ?? drawing.radius) + TypeScale.caption * 0.3 + CGFloat(ShapeMetrics.textGap) + lines
        let width = widths.max() ?? 0
        return CGRect(x: -width / 2, y: -bottom, width: width, height: bottom - top)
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
