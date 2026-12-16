import HaloKit
import SwiftUI

/// The node cards of pending requests, each beside its node, over the whole graph.
/// A full-size clear layer keeps the stack as large as the window, so each card's alignment guides
/// place it at its node even when it is the only card.
public struct CardLayer: View {
    let board: AskBoard
    let actions: AskActions
    let anchor: @MainActor (NodeID) -> NodeAnchor?

    public init(board: AskBoard, actions: AskActions, anchor: @escaping @MainActor (NodeID) -> NodeAnchor?) {
        self.board = board
        self.actions = actions
        self.anchor = anchor
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: Motion.Card.tick)) { context in
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(board.requests) { row in place(NodeCard(row: row, now: context.date, actions: actions), beside: row.node) }
                ForEach(board.answeredElsewhere(now: context.date)) { row in place(ElsewhereNote(row: row), beside: row.node) }
            }
        }
    }

    @ViewBuilder
    private func place(_ card: some View, beside node: NodeID) -> some View {
        if let point = anchor(node) {
            card.fixedSize()
                .alignmentGuide(.leading) { _ in -(point.center.x + point.radius + Metrics.Card.nodeGap) }
                .alignmentGuide(.top) { dimensions in -(point.center.y - dimensions.height / 2) }
        }
    }
}
