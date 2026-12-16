import HaloKit
import SwiftUI

/// The small glass card beside a node with a pending request: the tool, one line, the wait time,
/// and Allow, Deny and open the inspector. A risky request shows its tag, and its Allow takes no ⌘↩.
public struct NodeCard: View {
    let row: AskRow
    let now: Date
    let actions: AskActions

    public init(row: AskRow, now: Date, actions: AskActions) {
        self.row = row
        self.now = now
        self.actions = actions
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Card.spacing) {
            AskHeader(name: row.name, finish: row.finish, since: row.since, now: now)
            purpose
            if let rule = row.rule { RiskyTag(rule: rule) }
            CodeBox(text: row.call.summary, lineLimit: row.isRisky ? nil : 2)
            if let hint = row.hint { HintLine(text: hint) }
            buttons
        }
        .frame(width: Metrics.Card.nodeWidth)
        .askCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.name), \(AskText.purpose(row.call, folder: row.folder))")
    }

    private var purpose: some View {
        Button { actions.inspect(row.node) } label: {
            HStack(spacing: Metrics.Card.tagPadding.horizontal) {
                Image(systemName: AskText.symbol(row.call.verb))
                Text(AskText.purpose(row.call, folder: row.folder)).lineLimit(2).multilineTextAlignment(.leading)
            }
            .haloFont(.ui(TypeScale.body, .regular))
            .foregroundStyle(Tokens.Text.secondary.ink)
            .frame(minHeight: Metrics.hitArea, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open in the inspector")
    }

    private var buttons: some View {
        HStack(spacing: Metrics.Card.buttonSpacing) {
            CardButton(title: PermissionKeys.deny.title, command: .deny) {
                actions.decide(row.id, PermissionClicks.deny)
            }
            CardButton(title: PermissionKeys.allow.title, command: allowKey, primary: true) {
                actions.decide(row.id, PermissionClicks.allow)
            }
        }
    }

    /// ⌘↩ never allows a risky request. ⌥⌘↩ allows it once.
    private var allowKey: KeyCommand {
        row.isRisky ? .allowAlways : .allow
    }
}

/// The note a card shows for a few seconds after the terminal answered its request first.
public struct ElsewhereNote: View {
    let row: AskRow

    public init(row: AskRow) { self.row = row }

    public var body: some View {
        Label(AskText.elsewhere, systemImage: "terminal")
            .haloFont(.ui(TypeScale.body, .regular))
            .foregroundStyle(Tokens.Text.secondary.ink)
            .padding(Metrics.Card.padding)
            .haloGlass(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .accessibilityLabel("\(row.name): \(AskText.elsewhere)")
    }
}

/// The node cards over the graph, each beside its node. `anchor` gives a node's center in this view's space,
/// and its hit radius. The cards count their wait on the card clock.
public struct NodeCardLayer: View {
    let board: AskBoard
    let anchor: @MainActor (NodeID) -> NodeAnchor?
    let actions: AskActions

    public init(board: AskBoard, actions: AskActions, anchor: @escaping @MainActor (NodeID) -> NodeAnchor?) {
        self.board = board
        self.actions = actions
        self.anchor = anchor
    }

    public var body: some View {
        CardClock { now in
            ZStack(alignment: .topLeading) {
                ForEach(board.requests) { row in place(NodeCard(row: row, now: now, actions: actions), beside: row.node) }
                ForEach(board.answeredElsewhere(now: now)) { row in place(ElsewhereNote(row: row), beside: row.node) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

/// Where a node is on screen: its center, and the radius of its hit area.
public struct NodeAnchor: Sendable, Equatable {
    public var center: CGPoint
    public var radius: CGFloat

    public init(center: CGPoint, radius: CGFloat) {
        self.center = center
        self.radius = radius
    }
}

@MainActor public enum GraphAnchors {
    /// A node's anchor in the space of the view that shows the scene, with the origin at the top left.
    public static func anchor(of id: NodeID, in scene: GraphScene) -> NodeAnchor? {
        guard let position = scene.position(of: id), let view = scene.view else { return nil }
        let point = scene.convertPoint(toView: position)
        let center = view.isFlipped ? point : CGPoint(x: point.x, y: view.bounds.height - point.y)
        let ring = scene.drawing(of: id).map { CGFloat($0.radius) } ?? Metrics.hitArea / 2
        return NodeAnchor(center: center, radius: max(ring * scene.pose.zoom, Metrics.hitArea / 2))
    }
}
