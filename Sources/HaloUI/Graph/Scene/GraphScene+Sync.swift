import HaloKit
import SpriteKit

extension GraphScene {
    /// Adds, updates and removes node sprites. New nodes scale in from 0.6 and fade in. Gone nodes fade out.
    func syncNodes(_ next: [NodeID: NodeDrawing]) {
        let previous = drawings
        drawings = next
        for (id, drawing) in next where !drawing.isGone {
            let sprite = sprites[id] ?? add(id, appearing: previous[id] == nil)
            sprite.show(drawing, store: store)
        }
        for (id, sprite) in sprites where next[id]?.isGone ?? true {
            leave(id, sprite)
        }
        animating = next.compactMap { id, drawing in drawing.animates ? sprites[id] : nil }
    }

    private func add(_ id: NodeID, appearing: Bool) -> NodeSprite {
        let sprite = NodeSprite(id: id)
        sprite.position = startPosition(of: id)
        sprite.captionScale = captionScale
        sprites[id] = sprite
        nodeLayer.addChild(sprite)
        if appearing { appear(sprite) }
        return sprite
    }

    /// A new node starts where the layout has it, or on its owner.
    func startPosition(of id: NodeID) -> CGPoint {
        if let point = positions[id] { return point }
        if let owner = world.nodes[id]?.owner, let point = positions[owner] { return point }
        return .zero
    }

    private func appear(_ sprite: NodeSprite) {
        let reduced = options.reduceMotion
        let timing = reduced ? Motion.nodeAppearsReduced : Motion.nodeAppears
        let from = reduced ? 1 : Motion.appearScale
        timeline.run(AnimationKey.appear(sprite.id), Tween(timing) { [weak sprite] progress in
            sprite?.presence = CGFloat(min(1, progress))
            sprite?.setScale(CGFloat(from + (1 - from) * progress))
        })
    }

    private func leave(_ id: NodeID, _ sprite: NodeSprite) {
        sprites[id] = nil
        let timing = options.reduceMotion ? Motion.nodeAppearsReduced : Motion.nodeAppears
        let start = sprite.presence
        let fade = Tween(timing) { [weak sprite] progress in sprite?.presence = start * CGFloat(1 - progress) }
        timeline.run(AnimationKey.leave(id), fade.then { [weak sprite] in sprite?.removeFromParent() })
    }

    /// Adds, updates and removes lines, and starts a swell when a message leaves or a tool call runs.
    func syncLines(_ context: DrawingContext, previous: World?) {
        var seen = Set<EdgeID>()
        for edge in world.edges.values {
            guard let from = drawings[edge.from], let to = drawings[edge.to], !from.isGone, !to.isGone else { continue }
            seen.insert(edge.id)
            let look = looks.look(of: edge)
            let sprite = lines[edge.id] ?? addLine(edge.id)
            let sender = from.tones?.light ?? Tokens.Text.secondary
            sprite.show(LineDrawing.make(edge, look, in: context), sender: sender, store: store)
            react(edge, look: look, previous: previous)
            lineLooks[edge.id] = look
        }
        for (id, sprite) in lines where !seen.contains(id) {
            sprite.removeFromParent()
            lines[id] = nil
            lineLooks[id] = nil
        }
    }

    private func addLine(_ id: EdgeID) -> LineSprite {
        let sprite = LineSprite(id: id, texture: store.plain())
        lines[id] = sprite
        lineLayer.addChild(sprite)
        return sprite
    }

    /// A message entering travelling swells its line. Delivered lights the receiver once. A new tool call on an owns or uses line swells it too.
    private func react(_ edge: Edge, look: LineLook, previous: World?) {
        let before = lineLooks[edge.id]
        if look == .travelling, before != .travelling {
            swell(edge.id, gain: LineMetrics.swellGain)
        }
        if look == .delivered, before == .travelling {
            arrive(edge.to)
        }
        let isTool = edge.kind == .owns || edge.kind == .uses
        if isTool, let old = previous?.edges[edge.id], edge.last > old.last {
            swell(edge.id, gain: LineMetrics.toolSwellGain)
        }
    }

    /// The bulge runs from sender to receiver in 600 ms. With Reduce Motion the whole line brightens instead.
    func swell(_ id: EdgeID, gain: Double) {
        let reduced = options.reduceMotion
        let bulge = Tween(Motion.swell) { [weak self] progress in
            guard let line = self?.lines[id] else { return }
            if reduced {
                line.setSwell(position: 0, gain: 0, brighten: ShapeDetail.reducedBrighten * sin(.pi * progress))
            } else {
                line.setSwell(position: progress, gain: gain)
            }
        }
        timeline.run(AnimationKey.swell(id), bulge.then { [weak self] in self?.lines[id]?.setSwell(position: 0, gain: 0) })
    }

    /// The receiver's glow rises once for 300 ms.
    func arrive(_ id: NodeID) {
        timeline.run(AnimationKey.arrive(id), Tween(Motion.deliveredGlow) { [weak self] progress in
            self?.sprites[id]?.arrival = sin(.pi * progress)
        })
    }

    /// The project filter: every node, field and label of another project draws at 25%.
    func syncDimming(_ context: DrawingContext) {
        var dimmed = Set<NodeID>()
        for node in world.nodes.values where context.dims(node) { dimmed.insert(node.id) }
        for (id, sprite) in sprites { sprite.dimming = dimmed.contains(id) ? Metrics.filteredOpacity : 1 }
        fields.dim(dimmed)
        labels.dim(except: context.filter)
    }

    /// The color fields and the project labels.
    func syncLayers(_ context: DrawingContext) {
        let sessions: [(id: NodeID, radius: Double, tone: Tone)] = drawings.compactMap { id, drawing in
            guard !drawing.isGone, drawing.shape == .session || drawing.shape == .sleeping || drawing.shape == .dormant,
                  let tones = drawing.tones else { return nil }
            return (id, drawing.radius, tones.skyField)
        }
        fields.show(sessions, store: store)
        fields.isHidden = options.flatSky
        labels.show(projectLabels().map { $0.drawn(options) }, store: store)
    }

    /// Sends the layout what changed: the nodes, links and footprints, or only the orbits.
    func syncLayout() {
        let next = Topology.make(world, layoutDrawings(), layoutText())
        if next != topology {
            topology = next
            layout.load(next)
            awaitingLayout = true
        }
        let nextOrbits = Topology.orbits(world, drawings, reduceMotion: options.reduceMotion)
        if nextOrbits != orbits {
            orbits = nextOrbits
            layout.orbit(nextOrbits)
            awaitingLayout = true
        }
    }

    /// The drawings the layout keeps room for. A hover shows more text for a moment, and the graph does not move for it.
    /// While the camera heads for a zoom on the other side of a caption mark, the layout makes room for the captions
    /// that zoom shows.
    func layoutDrawings() -> [NodeID: NodeDrawing] {
        let zoom = layoutZoom ?? rig.pose.zoom
        let marks = [Metrics.captionZoom, Metrics.detailZoom]
        let crossing = marks.contains { (zoom < $0) != (rig.pose.zoom < $0) }
        guard hovered != nil || crossing else { return drawings }
        var context = context()
        context.hovered = nil
        context.zoom = zoom
        guard crossing else { return calm(context) }
        var next: [NodeID: NodeDrawing] = [:]
        for node in world.nodes.values { next[node.id] = NodeDrawing.make(node, looks.look(of: node), in: context) }
        return next
    }

    private func calm(_ context: DrawingContext) -> [NodeID: NodeDrawing] {
        guard let hovered, let node = world.nodes[hovered] else { return drawings }
        var calm = drawings
        calm[hovered] = NodeDrawing.make(node, looks.look(of: node), in: context)
        return calm
    }

    /// The caption scale the layout reserves, at the zoom the camera heads for, rounded up,
    /// and the size of each project label at it.
    func layoutText() -> LayoutText {
        let step = LayoutTuning.scaleStep
        let target = max(Metrics.captionMinimumScale, 1 / (layoutZoom ?? rig.pose.zoom))
        let scale = ceil(target / step) * step
        var labels: [ProjectID: CGSize] = [:]
        for label in projectLabels() { labels[label.project] = footprints.label(label.lines, scale: scale) }
        return LayoutText(scale: scale, footprints: footprints, labels: labels)
    }

    /// New textures for every sprite, after the texture scale changes.
    func rebuildSprites() {
        let current = drawings
        drawings = [:]
        for sprite in sprites.values { sprite.removeFromParent() }
        sprites = [:]
        for sprite in lines.values { sprite.removeFromParent() }
        lines = [:]
        syncNodes(current)
        let context = context()
        syncLines(context, previous: nil)
        syncLayers(context)
        syncDimming(context)
        open()
    }

    /// Captions keep at least their size on screen when the camera zooms out.
    var captionScale: CGFloat { max(Metrics.captionMinimumScale, 1 / rig.pose.zoom) }
}

/// The keys of the scene's timed changes.
enum AnimationKey: Hashable {
    case appear(NodeID)
    case leave(NodeID)
    case swell(EdgeID)
    case arrive(NodeID)
    case camera
}
