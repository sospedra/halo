import Foundation
import HaloKit

/// What the layout needs to know of the text: the caption scale it reserves, the sizes of the text, and the options.
struct LayoutText {
    let scale: CGFloat
    let footprints: FootprintMaker
    let options: GraphOptions
}

/// Builds what the layout needs from one node or one edge and the node drawings.
enum Topology {
    /// The node as the layout takes it, or nil while it is off the graph.
    static func node(for node: Node, _ drawing: NodeDrawing?, _ text: LayoutText) -> LayoutNode? {
        guard let drawing, !drawing.isGone else { return nil }
        let still = text.options.motion == .still
        var layout = base(node, drawing, still: still)
        layout.owner = node.owner
        layout.cluster = node.project
        layout.resting = drawing.shape == .dormant
        layout.footprint = still
            ? StillSlot.footprint(node, drawing, text.options)
            : text.footprints.footprint(drawing, captionScale: text.scale).rounded(to: LayoutTuning.widthStep)
        return layout
    }

    /// Sessions collide at R + 28 and pull toward their project. Owned things barely collide: a wider radius would
    /// hold them past the R + 30 their link asks for, and the pair would drift. Their footprints keep them apart.
    private static func base(_ node: Node, _ drawing: NodeDrawing, still: Bool) -> LayoutNode {
        guard isAgent(node), node.owner == nil else {
            return LayoutNode(id: node.id, radius: LayoutTuning.ownedCollide, charge: LayoutMetrics.ownedChargeShare)
        }
        var layout = LayoutNode(id: node.id, radius: reach(drawing, still: still) + LayoutMetrics.sessionClearance, charge: 1)
        layout.project = node.project
        return layout
    }

    static func isAgent(_ node: Node) -> Bool {
        node.kind == .session || node.kind == .teammate || node.kind == .subagent
    }

    /// The radius the layout counts from. In still motion a session's radius rounds up to a step, so the things
    /// it owns keep their place as it grows.
    static func reach(_ drawing: NodeDrawing, still: Bool) -> Double {
        let isSession = drawing.shape == .session || drawing.shape == .sleeping || drawing.shape == .dormant
        guard still, isSession else { return drawing.radius }
        return (drawing.radius / StillSlot.radiusStep).rounded(.up) * StillSlot.radiusStep
    }

    /// Owned things hold near their owner: R + 44 for subagents, R + 30 for the rest. Sessions that talk link at 220, weakly.
    static func link(for edge: Edge, _ drawings: [NodeID: NodeDrawing], still: Bool) -> LayoutLink? {
        guard let from = drawings[edge.from], let to = drawings[edge.to], !from.isGone, !to.isGone else { return nil }
        switch edge.kind {
        case .talks, .becomes:
            var link = LayoutLink(from: edge.from, to: edge.to, length: LayoutMetrics.talkLink)
            link.stiffness = LayoutMetrics.talkStiffness
            return link
        case .owns, .uses:
            let extra = to.shape == .subagent ? LayoutMetrics.subagentLink : LayoutMetrics.ownedLink
            return LayoutLink(from: edge.from, to: edge.to, length: reach(from, still: still) + extra)
        }
    }

    /// A thing a working session owns orbits it.
    static func orbits(_ edge: Edge, _ drawings: [NodeID: NodeDrawing]) -> Bool {
        guard edge.kind == .owns, drawings[edge.from]?.dot == .working, let owned = drawings[edge.to] else { return false }
        return !owned.isGone
    }
}
