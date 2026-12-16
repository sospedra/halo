import HaloKit
import SwiftUI

/// The node cards of pending requests, each beside its node, over the whole graph. A card takes the first spot
/// beside its node where it covers no node, no text and no other card, and keeps it while it stays clear.
/// `obstacles` gives the frames of every node and its text in this view's space, such as
/// `GraphScene.marksInView()`. Without it, the layer estimates them from the anchors of the World's nodes.
public struct CardLayer: View {
    let board: AskBoard
    let actions: AskActions
    let anchor: @MainActor (NodeID) -> NodeAnchor?
    let obstacles: (@MainActor () -> [CGRect])?

    public init(
        board: AskBoard, actions: AskActions, anchor: @escaping @MainActor (NodeID) -> NodeAnchor?,
        obstacles: (@MainActor () -> [CGRect])? = nil
    ) {
        self.board = board
        self.actions = actions
        self.anchor = anchor
        self.obstacles = obstacles
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: Motion.Card.tick)) { context in
            CardStack(obstacles: obstacles?() ?? estimated()) {
                ForEach(board.requests) { row in place(NodeCard(row: row, now: context.date, actions: actions), beside: row.node) }
                ForEach(board.answeredElsewhere(now: context.date)) { row in place(ElsewhereNote(row: row), beside: row.node) }
            }
        }
    }

    @ViewBuilder
    private func place(_ card: some View, beside node: NodeID) -> some View {
        if let point = anchor(node) {
            card.fixedSize().layoutValue(key: CardAnchorKey.self, value: CardAnchor(node: node, anchor: point))
        }
    }

    /// Every node of the World that is on the graph, with room for its text.
    private func estimated() -> [CGRect] {
        board.world.nodes.values.flatMap { node in anchor(node.id).map { CardObstacles.estimate(node, $0) } ?? [] }
    }
}

/// The node of a card and where that node is.
struct CardAnchor: Equatable {
    let node: NodeID
    let anchor: NodeAnchor
}

struct CardAnchorKey: LayoutValueKey {
    static let defaultValue: CardAnchor? = nil
}

/// Lays the cards out beside their nodes, as CardPlacement says, inside the space the toolbar and usage capsule leave.
struct CardStack: Layout {
    let obstacles: [CGRect]

    /// The spot each node's card took last time, so it keeps it.
    struct Cache {
        var spots: [NodeID: Int] = [:]
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let cards = subviews.compactMap { subview in subview[CardAnchorKey.self].map { (subview, $0) } }
        let requests = cards.map { CardPlacement.Request(node: $0.1.node, anchor: $0.1.anchor, size: $0.0.sizeThatFits(.unspecified)) }
        let room = CardPlacement.room(in: CGRect(origin: .zero, size: bounds.size))
        let placed = CardPlacement.place(requests, avoiding: obstacles, in: room, previous: cache.spots)
        for ((subview, card), spot) in zip(cards, placed) {
            let origin = CGPoint(x: bounds.minX + spot.frame.minX, y: bounds.minY + spot.frame.minY)
            subview.place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(spot.frame.size))
            cache.spots[card.node] = spot.spot
        }
    }
}

/// The frames a node and its text cover, estimated from its anchor when the scene's own marks are not at hand.
/// A session's name and up to three caption lines sit under it. A small shape has one label line.
enum CardObstacles {
    static let sessionText = CGSize(width: 180, height: 64)
    static let smallText = CGSize(width: 120, height: 18)

    static func estimate(_ node: Node, _ anchor: NodeAnchor) -> [CGRect] {
        let center = anchor.center
        let radius = anchor.radius
        let body = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
        let isSession = (node.kind == .session || node.kind == .teammate) && node.owner == nil
        let text = isSession ? sessionText : smallText
        let width = max(text.width, 2 * radius)
        let label = CGRect(x: center.x - width / 2, y: center.y + radius * (isSession ? 0.5 : 1), width: width, height: text.height)
        return [body, label]
    }
}
