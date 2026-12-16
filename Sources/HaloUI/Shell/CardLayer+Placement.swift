import Foundation
import HaloKit

/// Where each node card goes: beside its node, on the first spot where it covers no node, no text
/// and no other card. Spots run from the right of the node, centered, outward. When no spot is clear,
/// the card takes the one it overlaps least. All frames are in the view's space, with the origin at the top left.
public enum CardPlacement {
    /// One card to place: its node, where the node is, and the card's size.
    public struct Request: Sendable, Equatable {
        public var node: NodeID
        public var anchor: NodeAnchor
        public var size: CGSize

        public init(node: NodeID, anchor: NodeAnchor, size: CGSize) {
            self.node = node
            self.anchor = anchor
            self.size = size
        }
    }

    /// The frame of each card, in the order of the requests. A card keeps its spot of `previous`
    /// while that spot stays clear, so cards do not hop as the graph moves.
    public static func place(
        _ requests: [Request], avoiding obstacles: [CGRect], in bounds: CGRect, previous: [NodeID: Int] = [:]
    ) -> [(frame: CGRect, spot: Int)] {
        var placed: [CGRect] = []
        var result: [(frame: CGRect, spot: Int)] = []
        for request in requests {
            let room = Room(obstacles: obstacles, cards: placed, bounds: bounds)
            let choice = room.best(spots(for: request), keeping: previous[request.node])
            placed.append(choice.frame)
            result.append(choice)
        }
        return result
    }

    /// The part of a view cards may cover: clear of the toolbar capsules at the top and the usage capsule
    /// at the bottom, a small margin from the sides.
    public static func room(in view: CGRect) -> CGRect {
        let insets = Metrics.fitInsets
        let side = CardSpots.margin
        return CGRect(x: view.minX + side, y: view.minY + insets.top, width: view.width - 2 * side, height: view.height - insets.top - insets.bottom)
    }

    /// Every spot beside a node, nearest first: on each of the four sides, sliding along it in steps of an eighth
    /// of the card, then the same a step further out. At one distance, right comes first, then left, above and below.
    static func spots(for request: Request) -> [(rect: CGRect, rank: CGFloat)] {
        let reach = request.anchor.radius + Metrics.Card.nodeGap
        var spots: [(rect: CGRect, rank: CGFloat)] = []
        for ring in 0..<CardSpots.rings {
            let out = reach + CGFloat(ring) * CardSpots.step
            for (side, edge) in CardSpots.Side.allCases.enumerated() {
                for slide in CardSpots.slides {
                    let rect = edge.spot(request.anchor.center, request.size, out: out, slide: slide)
                    let rank = CGFloat(ring) * CardSpots.step + abs(slide) * CardSpots.slideCost + CGFloat(side)
                    spots.append((rect, rank))
                }
            }
        }
        return spots.sorted { $0.rank < $1.rank }
    }
}

/// The steps of the spots: how far a card slides along a side, as shares of its own size, and how far out it moves.
enum CardSpots {
    static let slides: [CGFloat] = stride(from: -1, through: 1, by: 0.125).map { CGFloat($0) }
    static let rings = 7
    static let step: CGFloat = 32
    /// Sliding a whole card's length along a side counts as moving this far out.
    static let slideCost: CGFloat = 96
    /// Cards keep this far from the sides of the view.
    static let margin: CGFloat = 12
    /// When no spot is clear, each point a spot lies further from its node counts as covering this much area.
    static let distanceCost: CGFloat = 20
    /// Overlapping another card costs this many times overlapping a node or its text.
    static let cardWeight: CGFloat = 10

    enum Side: CaseIterable {
        case right, left, above, below

        /// The card's frame on this side, `out` from the node's center, slid along the side by a share of its size.
        func spot(_ center: CGPoint, _ size: CGSize, out: CGFloat, slide: CGFloat) -> CGRect {
            let x = center.x - size.width / 2 + slide * size.width
            let y = center.y - size.height / 2 + slide * size.height
            switch self {
            case .right: return CGRect(x: center.x + out, y: y, width: size.width, height: size.height)
            case .left: return CGRect(x: center.x - out - size.width, y: y, width: size.width, height: size.height)
            case .above: return CGRect(x: x, y: center.y - out - size.height, width: size.width, height: size.height)
            case .below: return CGRect(x: x, y: center.y + out, width: size.width, height: size.height)
            }
        }
    }
}

/// What a card must keep clear of: nodes and their text, the cards already placed, and the edges of the view.
struct Room {
    let obstacles: [CGRect]
    let cards: [CGRect]
    let bounds: CGRect

    /// The first clear spot, the kept one first. Else the spot that covers least, counting distance as cover,
    /// so a card that cannot be clear stays near its node.
    func best(_ spots: [(rect: CGRect, rank: CGFloat)], keeping kept: Int?) -> (frame: CGRect, spot: Int) {
        if let kept, spots.indices.contains(kept), cost(spots[kept].rect) == 0 { return (spots[kept].rect, kept) }
        var best = (frame: spots.first?.rect ?? .zero, spot: 0, cost: CGFloat.infinity)
        for (index, spot) in spots.enumerated() {
            let cost = cost(spot.rect)
            if cost == 0 { return (spot.rect, index) }
            let score = cost + spot.rank * CardSpots.distanceCost
            if score < best.cost { best = (spot.rect, index, score) }
        }
        return (best.frame, best.spot)
    }

    /// The area a spot covers: of nodes and text, of other cards at a higher price, and outside the view.
    func cost(_ spot: CGRect) -> CGFloat {
        let nodes = obstacles.reduce(0) { $0 + Self.area(spot.intersection($1)) }
        let others = cards.reduce(0) { $0 + Self.area(spot.intersection($1)) } * CardSpots.cardWeight
        let outside = Self.area(spot) - Self.area(spot.intersection(bounds))
        return nodes + others + outside * CardSpots.cardWeight
    }

    static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull || rect.isEmpty ? 0 : rect.width * rect.height
    }
}
