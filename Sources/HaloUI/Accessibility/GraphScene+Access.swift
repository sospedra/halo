import HaloKit
import SpriteKit

/// One text the graph draws: what it says, where it shows, its size on screen and its drawn tones.
public struct GraphText: Sendable, Equatable {
    public let text: String
    /// Where the text shows in the view, in points from the top left.
    /// A curved name covers the square around its node.
    public let frame: CGRect
    /// The point size on screen.
    public let size: CGFloat
    /// The tones it draws in, after the contrast rules.
    public let tones: [Tone]
}

extension ProjectLabelLayer.Label {
    /// The label at the text size, in the tones of the contrast settings.
    func drawn(_ options: GraphOptions) -> Self {
        Self(project: project, lines: lines.map { AccessDrawing.label($0, options) }, members: members)
    }
}

extension GraphScene {
    /// Where a point of the scene shows in a view of the scene's size, with the origin at the bottom left.
    public func viewPoint(of point: CGPoint) -> CGPoint {
        let pose = rig.pose
        return CGPoint(
            x: (point.x - pose.center.x) * pose.zoom + size.width / 2,
            y: (point.y - pose.center.y) * pose.zoom + size.height / 2
        )
    }

    /// A node's hit area in the view, with the origin at the bottom left: 28 pt or more across, at any zoom.
    public func accessibilityRect(of id: NodeID) -> CGRect? {
        guard let center = positions[id], let drawing = drawings[id], !drawing.isGone else { return nil }
        let point = viewPoint(of: center)
        let radius = max(CGFloat(drawing.hitRadius) * rig.pose.zoom, Metrics.hitArea / 2)
        return CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
    }

    /// Every text the graph draws now: names, captions and project labels.
    public func texts() -> [GraphText] {
        settle()
        let nodes = sprites.values.filter { !$0.isHidden && $0.parent != nil }.flatMap(texts(of:))
        let projects = labels.labels.values.flatMap { texts($0.label.lines.reversed(), $0.node.children) }
        return nodes + projects
    }

    private func texts(of sprite: NodeSprite) -> [GraphText] {
        guard let drawing = sprite.drawing else { return [] }
        let name = drawing.name.map { [($0, sprite.label as SKNode)] } ?? []
        let captions = zip(drawing.captions, sprite.captions.children).map { ($0, $1) }
        return (name + (drawing.captions.count == sprite.captions.children.count ? captions : []))
            .filter { !$0.1.isHidden }
            .map { text($0.0, $0.1) }
    }

    private func texts(_ lines: [CaptionLine], _ nodes: [SKNode]) -> [GraphText] {
        guard lines.count == nodes.count else { return [] }
        return zip(lines, nodes).map { text($0, $1) }
    }

    private func text(_ line: CaptionLine, _ node: SKNode) -> GraphText {
        let frame = viewFrame(of: node)
        let scale = frame.width / max(node.frame.width, 1)
        return GraphText(text: line.text, frame: frame, size: line.style.size * scale, tones: line.runs.map { AccessDrawing.drawn($0.tone) })
    }

    /// A node's frame in the view, in points from the top left.
    private func viewFrame(of node: SKNode) -> CGRect {
        let box = node.frame
        guard let parent = node.parent else { return .zero }
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY)].map { viewPoint(of: convert($0, from: parent)) }
        let rect = CGRect(x: corners[0].x, y: corners[0].y, width: corners[1].x - corners[0].x, height: corners[1].y - corners[0].y).standardized
        return CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Draws the sky alone, with no line, node or label, so a check can read what lies behind the text.
    public func showsSkyOnly(_ on: Bool) {
        for layer in [lineLayer, nodeLayer, labels] { layer.isHidden = on }
    }
}
