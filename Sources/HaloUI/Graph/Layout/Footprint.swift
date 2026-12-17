import Foundation
import HaloKit

/// What a node covers on the graph, relative to its center: its shape, its name and its captions.
/// The layout keeps the footprints of different nodes apart, so no text covers another node or its text.
public struct Footprint: Sendable, Hashable {
    /// The shape, never smaller than the hit area.
    public var body: CGRect
    /// The name, curved under the ring or straight under the node.
    public var name: CGRect?
    /// Every caption line, as one block.
    public var captions: CGRect?

    public init(body: CGRect) { self.body = body }

    public var parts: [CGRect] { [body] + [name, captions].compactMap { $0 } }
    public var bounds: CGRect { parts.reduce(body) { $0.union($1) } }

    /// The square of the drawn shape: the ring and its width for a session, the hit area for the small shapes.
    public static func body(of drawing: NodeDrawing) -> CGRect {
        let half = CGFloat(max(extent(of: drawing), drawing.hitRadius))
        return CGRect(x: -half, y: -half, width: 2 * half, height: 2 * half)
    }

    private static func extent(of drawing: NodeDrawing) -> Double {
        let geometry = SessionGeometry(ringRadius: drawing.radius)
        switch drawing.shape {
        case .session, .sleeping, .dormant:
            return drawing.teammate ? geometry.teammateRadius + 1 : drawing.radius + geometry.ringWidth
        case .subagent:
            return drawing.radius + ShapeMetrics.subagentRingGap + ShapeMetrics.subagentRingWidth
        default:
            return drawing.radius
        }
    }

    /// The same footprint with the caption block widened to a step, so a caption that ticks a minute keeps its size.
    func rounded(to step: Double) -> Footprint {
        guard let block = captions, step > 0 else { return self }
        var copy = self
        let width = ceil(Double(block.width) / step) * step
        copy.captions = CGRect(x: -width / 2, y: Double(block.minY), width: width, height: Double(block.height))
        return copy
    }
}

/// Where the text of a node sits, relative to its center. The sprites and the footprints read the same rules.
enum NodeText {
    static let gap = CGFloat(ShapeMetrics.textGap)

    /// The center of a straight name, under the shape.
    static func nameCenter(_ drawing: NodeDrawing, height: CGFloat) -> CGFloat {
        -(CGFloat(drawing.radius) + gap + height / 2)
    }

    /// Where the first caption line starts: under the curved name, under the straight name, or under the shape.
    static func captionTop(_ drawing: NodeDrawing, nameHeight: CGFloat?) -> CGFloat {
        if let radius = drawing.nameRadius, let line = drawing.name { return -(CGFloat(radius) + line.style.size * 0.3 + gap) }
        if let nameHeight, drawing.name != nil { return nameCenter(drawing, height: nameHeight) - nameHeight / 2 - TypeScale.captionLeading }
        return -(CGFloat(drawing.radius) + gap)
    }

    /// The center of each caption line under the top of the block, before the caption scale, and the block's height.
    /// Each bitmap holds a point of margin above and below, so two lines overlap by two points.
    static func lines(_ heights: [CGFloat]) -> (centers: [CGFloat], height: CGFloat) {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var centers: [CGFloat] = []
        for height in heights {
            centers.append(top - height / 2)
            bottom = top - height
            top -= height - 2 + TypeScale.captionLeading
        }
        return (centers, -bottom)
    }

    /// The box of a name curved on a baseline circle: the glyphs sit inside the circle, centered at the bottom.
    static func arc(width: CGFloat, ascent: CGFloat, descent: CGFloat, radius: Double) -> CGRect {
        let half = min(Double(width) / 2 / max(radius, 1), .pi)
        let inner = radius - Double(ascent)
        let outer = radius + Double(descent)
        var points = [CGPoint(x: 0, y: -outer)]
        for angle in [-Double.pi / 2 - half, -Double.pi / 2 + half] {
            points += [polar(inner, angle), polar(outer, angle)]
        }
        if half >= .pi / 2 { points += [CGPoint(x: -outer, y: 0), CGPoint(x: outer, y: 0)] }
        if half >= .pi { points.append(CGPoint(x: 0, y: outer)) }
        return bounding(points).insetBy(dx: -1, dy: -1)
    }

    static func bounding(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        let minX = xs.min() ?? 0
        let minY = ys.min() ?? 0
        return CGRect(x: minX, y: minY, width: (xs.max() ?? 0) - minX, height: (ys.max() ?? 0) - minY)
    }
}

/// Builds footprints from drawings, with the sizes the text rasters give. It keeps the sizes it measured.
final class FootprintMaker {
    private var sizes: [CaptionLine: CGSize] = [:]
    private var metrics: [CaptionLine: (width: CGFloat, ascent: CGFloat, descent: CGFloat)] = [:]
    private var arcs: [ArcKey: CGRect] = [:]
    static let limit = 4_096

    /// The footprint of a drawing, with its captions at a scale.
    func footprint(_ drawing: NodeDrawing, captionScale: CGFloat) -> Footprint {
        var footprint = Footprint(body: Footprint.body(of: drawing))
        var nameHeight: CGFloat?
        if let line = drawing.name {
            if let radius = drawing.nameRadius {
                footprint.name = nameArc(line, radius: radius)
            } else {
                let size = canvas(line)
                nameHeight = size.height
                let center = NodeText.nameCenter(drawing, height: size.height)
                footprint.name = CGRect(x: -size.width / 2, y: center - size.height / 2, width: size.width, height: size.height)
            }
        }
        footprint.captions = captions(drawing, nameHeight: nameHeight, scale: captionScale)
        return footprint
    }

    private func captions(_ drawing: NodeDrawing, nameHeight: CGFloat?, scale: CGFloat) -> CGRect? {
        guard !drawing.captions.isEmpty else { return nil }
        let sizes = drawing.captions.map(canvas)
        let block = NodeText.lines(sizes.map(\.height)).height * scale
        let width = (sizes.map(\.width).max() ?? 0) * scale
        let top = NodeText.captionTop(drawing, nameHeight: nameHeight)
        return CGRect(x: -width / 2, y: top - block, width: width, height: block)
    }

    /// The box of a curved name, as it fits its arc.
    func nameArc(_ line: CaptionLine, radius: Double) -> CGRect {
        let key = ArcKey(line: line, radius: radius)
        if let hit = arcs[key] { return hit }
        if arcs.count >= Self.limit { arcs.removeAll() }
        let measured = measure(CurvedName.fitted(line, radius: radius))
        let box = NodeText.arc(width: measured.width, ascent: measured.ascent, descent: measured.descent, radius: radius)
        arcs[key] = box
        return box
    }

    struct ArcKey: Hashable {
        let line: CaptionLine
        let radius: Double
    }

    /// The size of the bitmap of a caption line.
    func canvas(_ line: CaptionLine) -> CGSize {
        if let hit = sizes[line] { return hit }
        if sizes.count >= Self.limit { sizes.removeAll() }
        let size = TextRaster.canvasSize(line)
        sizes[line] = size
        return size
    }

    func measure(_ line: CaptionLine) -> (width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        if let hit = metrics[line] { return hit }
        if metrics.count >= Self.limit { metrics.removeAll() }
        let measured = TextRaster.metrics(line)
        metrics[line] = measured
        return measured
    }

    /// The size of a project label: its lines stacked, at a scale.
    func label(_ lines: [CaptionLine], scale: CGFloat) -> CGSize {
        let sizes = lines.map(canvas)
        let width = sizes.map(\.width).max() ?? 0
        let height = sizes.map(\.height).reduce(0, +)
        return CGSize(width: width * scale, height: height * scale)
    }
}

/// The label of a project sits above its sessions, centered on them.
enum ClusterLabel {
    /// The space between the label and the top of its sessions.
    static let lift: CGFloat = 14

    /// The bottom center of the label over the bodies of a project's sessions.
    static func origin(over bodies: [CGRect]) -> CGPoint? {
        guard let first = bodies.first else { return nil }
        let box = bodies.dropFirst().reduce(first) { $0.union($1) }
        return CGPoint(x: box.midX, y: box.maxY + lift)
    }

    static func frame(_ size: CGSize, over bodies: [CGRect]) -> CGRect? {
        guard let origin = origin(over: bodies) else { return nil }
        return CGRect(x: origin.x - size.width / 2, y: origin.y, width: size.width, height: size.height)
    }
}

/// The room the layout keeps around text and between projects, and the shares that keep projects compact.
/// They tune the layout, not a drawing, so they live with it.
enum LayoutTuning {
    /// Two footprints keep this much space between them.
    static let gap = 4.0
    /// Two project clusters keep this much space between their boxes, labels included.
    static let clusterGap = 32.0
    /// Sessions of different projects repel at this share of the session charge. Cluster boxes keep projects apart.
    static let crossProjectCharge = 0.05
    /// A dormant session feels this share of its project's pull, so it settles at the edge of the cluster,
    /// and carries this share of the session charge, so the cluster stays compact.
    static let restingPull = 0.35
    static let restingCharge = 0.05
    /// The session charge reaches this far, so a crowded project stays one compact cluster.
    static let chargeRange = 200.0
    /// The most overlap passes per tick, and when the forces come to rest. A pass that moves nothing ends them.
    static let passes = 8
    static let finalPasses = 200
    /// After a change of text alone, footprints part for this many ticks at most, with the forces at rest.
    static let partingTicks = 240
    /// A caption block's width rounds up to this step in the layout.
    static let widthStep = 8.0
    /// The caption scale the layout reserves rounds up to this step.
    static let scaleStep = 0.125
    /// New sessions of a new project start on a sunflower of this step. Projects take seats on a wider one.
    static let sessionStep = 64.0
    static let projectStep = 230.0
    /// A session weighs this many owned things when two footprints part.
    static let sessionWeight = 4.0
    /// The collide radius of an owned thing: less than the 2 pt between a session's R + 28 and its link's R + 30.
    static let ownedCollide = 1.0
    /// An orbiting thing eases back to its link length by this share per tick, after a footprint pushed it out.
    static let orbitReturn = 0.05
    /// The golden angle, in radians, between two seats of a sunflower.
    static let goldenAngle = 2.399_963

    // The still layout.
    /// Rings of places around an owner: this far apart, with a place every so many points along each.
    static let stillRings = 24
    static let stillRingStep = 30.0
    static let stillArc = 30.0
    /// Places for a session spiral out from its project's sessions on this step, wider than tall, and a new
    /// project looks for room on a wider one, clear of a square of this reach per root of its sessions.
    static let stillSessionStep = 40.0
    static let stillProjectStep = 90.0
    static let stillProjectReach = 70.0
    static let stillProjectMargin = 60.0
    static let stillSeats = 1_200
    static let stillAspect = 1.5
    /// Two sessions keep this much beyond their collide radii, room for one ring of owned things each.
    static let stillPitch = 36.0
    /// The furthest a session's collide radius and the pitch reach, for the search of its neighbours.
    static let stillReach = 128.0
    /// The side of a cell of the grid that finds a place's neighbours.
    static let stillCell = 160.0
    /// Things sent to a new place by a label or a session that grew settle in this many rounds.
    static let stillRounds = 6
    /// The longest chain of owners.
    static let stillDepth = 4
}

/// One thing the graph draws, and where: a node's shape, its name, its captions, or a project's label.
public struct GraphMark: Sendable, Hashable {
    public enum Kind: Sendable, Hashable { case shape, name, captions, project }

    public var kind: Kind
    /// The node of a shape, name or captions.
    public var node: NodeID?
    /// The project of a project label.
    public var project: ProjectID?
    /// The frame in the scene's space.
    public var frame: CGRect

    public init(kind: Kind, node: NodeID? = nil, project: ProjectID? = nil, frame: CGRect) {
        self.kind = kind
        self.node = node
        self.project = project
        self.frame = frame
    }
}
