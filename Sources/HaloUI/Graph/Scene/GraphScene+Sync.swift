import HaloKit
import SpriteKit

extension GraphScene {
    // MARK: - Node sprites

    /// A new node's sprite. It scales in from 0.6 and fades in, and waits out of sight until the layout places it.
    func add(_ id: NodeID, appearing: Bool) -> NodeSprite {
        let sprite = NodeSprite(id: id)
        sprite.position = startPosition(of: id)
        sprite.isHidden = positions[id] == nil
        sprite.captionScale = captionScale
        sprite.sharpen(to: sharpness(at: sprite.position), store: store)
        sprites[id] = sprite
        nodeLayer.addChild(sprite)
        if appearing, animates { appear(sprite) }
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

    /// A node that left the graph fades out, then its sprite goes.
    func leave(_ id: NodeID, _ sprite: NodeSprite) {
        sprites[id] = nil
        animating[id] = nil
        let timing = options.reduceMotion ? Motion.nodeAppearsReduced : Motion.nodeAppears
        let start = sprite.presence
        let fade = Tween(timing) { [weak sprite] progress in sprite?.presence = start * CGFloat(1 - progress) }
        guard animates else { return sprite.removeFromParent() }
        timeline.run(AnimationKey.leave(id), fade.then { [weak sprite] in sprite?.removeFromParent() })
    }

    // MARK: - Lines

    /// Brings one line in line with its edge: adds it, draws it again or takes it away.
    /// A swell starts when a message leaves or a tool call runs.
    func syncLine(_ id: EdgeID, _ context: DrawingContext, before: Date?) {
        work.lines += 1
        guard let edge = world.edges[id], let from = drawings[edge.from], let to = drawings[edge.to], !from.isGone, !to.isGone else {
            return removeLine(id)
        }
        let look = looks.look(of: edge)
        let isNew = lines[id] == nil
        let sprite = lines[id] ?? addLine(id)
        let drawing = LineDrawing.make(edge, look, in: context)
        let sender = from.tones?.light ?? Tokens.Text.secondary
        if isNew || drawing != sprite.drawing || sender != sprite.sender { sprite.show(drawing, sender: sender, store: store) }
        if isNew { placeLine(id) }
        react(edge, look: look, before: before)
        lineLooks[id] = look
    }

    private func removeLine(_ id: EdgeID) {
        lines[id]?.removeFromParent()
        lines[id] = nil
        lineLooks[id] = nil
        if world.edges[id] == nil { index.drop(edge: id) }
    }

    private func addLine(_ id: EdgeID) -> LineSprite {
        let sprite = LineSprite(id: id, texture: store.plain())
        lines[id] = sprite
        lineLayer.addChild(sprite)
        return sprite
    }

    /// A message entering travelling swells its line. Delivered lights the receiver once. A new tool call on an owns or uses line swells it too.
    private func react(_ edge: Edge, look: LineLook, before: Date?) {
        let old = lineLooks[edge.id]
        if look == .travelling, old != .travelling {
            swell(edge.id, gain: LineMetrics.swellGain)
        }
        if look == .delivered, old == .travelling {
            arrive(edge.to)
        }
        let isTool = edge.kind == .owns || edge.kind == .uses
        if isTool, let before, edge.last > before {
            swell(edge.id, gain: LineMetrics.toolSwellGain)
        }
    }

    /// The bulge runs from sender to receiver in 600 ms. With Reduce Motion the whole line brightens instead.
    func swell(_ id: EdgeID, gain: Double) {
        guard animates else { return }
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
        guard animates else { return }
        timeline.run(AnimationKey.arrive(id), Tween(Motion.deliveredGlow) { [weak self] progress in
            self?.sprites[id]?.arrival = sin(.pi * progress)
        })
    }

    // MARK: - Fields, labels, dimming and detail

    /// The color fields: a soft disc under each session, the largest 24.
    func syncFields() {
        let sessions: [(id: NodeID, radius: Double, tone: Tone)] = index.agents.compactMap { id in
            guard let drawing = drawings[id], !drawing.isGone, let tones = drawing.tones else { return nil }
            return (id, drawing.radius, tones.skyField)
        }
        fields.show(sessions, store: store)
        fields.isHidden = options.flatSky
        fields.place(positions)
        fields.dim { [self] in dims($0) }
    }

    /// The project labels, in the tones and at the size the options ask.
    func syncLabels() {
        labels.show(projectLabels().map { $0.drawn(options) }, store: store, sharpness: TextureStore.sharpness(for: rest.zoom))
        labels.dim(except: projectFilter)
        placeLabels()
    }

    /// The project filter: every node of another project draws at 25%, with its field and its label.
    func dim(_ ids: Set<NodeID>, everything: Bool) {
        for id in ids { sprites[id]?.dimming = dims(id) ? Metrics.filteredOpacity : 1 }
        guard everything else { return }
        fields.dim { [self] in dims($0) }
        labels.dim(except: projectFilter)
    }

    private func dims(_ id: NodeID) -> Bool {
        guard let projectFilter, let node = world.nodes[id] else { return false }
        return node.project != projectFilter
    }

    /// Far out, lines inside a project hide and tiny nodes draw their shape alone, so a graph of thousands of
    /// nodes stays in its frame budget. At zoom 0.4 and closer everything draws as the spec shows it.
    func detail(_ ids: Set<NodeID>, lines edges: Set<EdgeID>) {
        let zoom = rest.zoom
        let far = zoom < Metrics.farZoom
        for id in ids {
            guard let sprite = sprites[id], let drawing = drawings[id] else { continue }
            sprite.setTiny(far && CGFloat(drawing.radius) * zoom < Metrics.tinyRadius, store: store)
            animating[id] = drawing.animates && !sprite.isTiny ? sprite : nil
        }
        for id in edges {
            guard let line = lines[id] else { continue }
            let hidden = far && isInternal(id)
            guard hidden != line.isHidden else { continue }
            line.isHidden = hidden
            if !hidden { placeLine(id) }
        }
    }

    func applyDetail() { detail(Set(sprites.keys), lines: Set(lines.keys)) }

    /// A line between two nodes of one project.
    private func isInternal(_ id: EdgeID) -> Bool {
        guard let edge = world.edges[id], let from = world.nodes[edge.from], let to = world.nodes[edge.to] else { return false }
        return from.project == to.project
    }

    // MARK: - Layout

    /// Tells the layout what differs for these nodes and lines: nothing when their footprints and links stand.
    func syncLayout(nodes ids: Set<NodeID>, edges: Set<EdgeID>, labels: Bool) {
        let text = layoutText()
        var change = LayoutChange()
        if layoutMotion != options.motion {
            layoutMotion = options.motion
            change.motion = options.motion
        }
        for id in ids { note(layoutNode: id, text, in: &change) }
        for id in edges { note(layoutLink: id, in: &change) }
        if labels || text.scale != layoutScale { change.labels = labelSizes(text) }
        layoutScale = text.scale
        syncOrbits(edges)
        guard !change.isEmpty else { return }
        layout.change(change)
        awaitingLayout = true
        work.layouts += 1
    }

    private func note(layoutNode id: NodeID, _ text: LayoutText, in change: inout LayoutChange) {
        let next = world.nodes[id].flatMap { Topology.node(for: $0, layoutDrawing(of: id), text) }
        guard next != layoutNodes[id] else { return }
        layoutNodes[id] = next
        guard let next else { return change.removed.append(id) }
        change.nodes.append(next)
    }

    private func note(layoutLink id: EdgeID, in change: inout LayoutChange) {
        let next = world.edges[id].flatMap { Topology.link(for: $0, drawings, still: options.motion == .still) }
        guard next != layoutLinks[id] else { return }
        layoutLinks[id] = next
        guard let next else { return change.removedLinks.append(id) }
        change.links[id] = next
    }

    /// The size of each project label, or nil when none differs from what the layout holds.
    private func labelSizes(_ text: LayoutText) -> [ProjectID: CGSize]? {
        var sizes: [ProjectID: CGSize] = [:]
        let scale = options.motion == .still ? StillSlot.labelScale : text.scale
        for label in projectLabels() { sizes[label.project] = footprints.label(label.drawn(options).lines, scale: scale) }
        guard sizes != layoutLabels else { return nil }
        layoutLabels = sizes
        return sizes
    }

    /// Things a working session owns orbit it, in lively motion and without Reduce Motion.
    private func syncOrbits(_ edges: Set<EdgeID>) {
        let turns = options.motion == .lively && !options.reduceMotion
        var changed = false
        for id in edges {
            let owned = world.edges[id].flatMap { turns && Topology.orbits($0, drawings) ? $0 : nil }
            guard owned?.to != orbitLines[id] else { continue }
            if let old = orbitLines[id] { orbits[old] = nil }
            orbitLines[id] = owned?.to
            if let owned { orbits[owned.to] = owned.from }
            changed = true
        }
        guard changed else { return }
        layout.orbit(orbits)
        awaitingLayout = true
    }

    /// The drawing the layout keeps room for. A hover shows more text for a moment, and the graph does not move
    /// for it. While the camera heads for a zoom that draws nodes differently, past a caption mark or at another
    /// name size, the lively layout makes room for the text that zoom shows. The still layout keeps one slot per
    /// node at every zoom, so it reads the drawing as it is.
    func layoutDrawing(of id: NodeID) -> NodeDrawing? {
        guard options.motion == .lively, let node = world.nodes[id] else { return drawings[id] }
        let zoom = layoutZoom ?? rest.zoom
        let crossing = Self.drawsDifferently(zoom, rest.zoom)
        guard hovered == id || crossing else { return drawings[id] }
        var context = context()
        context.hovered = nil
        context.zoom = zoom
        if index.agents.contains(id) { context.activity[id] = activity.bars(id, now: context.now) }
        return NodeDrawing.make(node, looks.look(of: node), in: context)
    }

    /// The caption scale the layout reserves, at the zoom the camera heads for, rounded up.
    func layoutText() -> LayoutText {
        let step = LayoutTuning.scaleStep
        let target = max(Metrics.captionMinimumScale, 1 / (layoutZoom ?? rest.zoom))
        let scale = options.motion == .still ? StillSlot.lineScale : ceil(target / step) * step
        return LayoutText(scale: scale, footprints: footprints, options: options)
    }

    /// Sends the lively layout every footprint again, at the text scale of the zoom the camera heads for.
    func reserveText() {
        guard options.motion == .lively else { return }
        syncLayout(nodes: Set(drawings.keys), edges: [], labels: true)
    }

    /// New textures for every sprite, after the texture scale changes.
    func rebuildSprites() {
        for sprite in sprites.values { sprite.removeFromParent() }
        sprites = [:]
        animating = [:]
        for sprite in lines.values { sprite.removeFromParent() }
        lines = [:]
        drawings = [:]
        labels.show([], store: store)
        redrawEverything()
    }

    /// Captions keep at least their size on screen when the camera zooms out.
    var captionScale: CGFloat { max(Metrics.captionMinimumScale, 1 / rest.zoom) }
}

/// The keys of the scene's timed changes.
enum AnimationKey: Hashable {
    case appear(NodeID)
    case leave(NodeID)
    case swell(EdgeID)
    case arrive(NodeID)
    case camera
}
