import HaloKit
import SpriteKit

extension GraphScene {
    /// One frame: what the patches since the last frame changed, the timeline, the layout buffer once,
    /// the motion of the nodes, the camera's rest, then the gate.
    override public func update(_ currentTime: TimeInterval) {
        frameCount += 1
        tickClock()
        flush(within: .seconds(Motion.passBudget))
        timeline.step(to: currentTime)
        let frame = layout.current()
        if frame.version != layoutVersion {
            layoutVersion = frame.version
            awaitingLayout = false
            read(frame)
        }
        holdFit(frame)
        for sprite in animating.values { sprite.tick(currentTime) }
        restCamera(at: currentTime)
        sharpenSome()
        gate.set(open: !rests && wantsFrames(frame))
        if !gate.isOpen { scheduleRefresh() }
    }

    /// Reads the positions of one layout frame and moves what hangs on the nodes that moved.
    func read(_ frame: LayoutFrame) {
        var moved: [NodeID] = []
        for (index, id) in frame.ids.enumerated() where index < frame.points.count {
            let point = CGPoint(x: CGFloat(frame.points[index].x), y: CGFloat(frame.points[index].y))
            guard positions[id] != point, drawings[id] != nil else { continue }
            positions[id] = point
            moved.append(id)
        }
        place(moved)
        let origins = frame.labels.mapValues { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        guard origins != labelOrigins else { return }
        labelOrigins = origins
        placeLabels()
        boundsChanged = true
    }

    /// Moves the sprites of these nodes, their lines and their fields, and the labels when a session moved.
    /// When most of the graph moved, as while the forces run, every line moves, with no search for the lines of each node.
    func place(_ moved: [NodeID]) {
        guard !moved.isEmpty else { return }
        for id in moved {
            guard let sprite = sprites[id], let point = positions[id] else { continue }
            sprite.position = point
            sprite.isHidden = false
        }
        placeLines(of: moved)
        fields.place(positions)
        if options.motion == .lively || moved.contains(where: { index.agents.contains($0) }) { placeLabels() }
        boundsChanged = true
        follow()
    }

    private func placeLines(of moved: [NodeID]) {
        guard moved.count * Self.mostMoved < sprites.count else {
            for id in lines.keys { placeLine(id) }
            return
        }
        var edges = Set<EdgeID>()
        for id in moved { edges.formUnion(index.lines[id] ?? []) }
        for id in edges { placeLine(id) }
    }

    /// A frame in which one node in this many moved counts as one where most of the graph moved.
    static let mostMoved = 4

    func placeLine(_ id: EdgeID) {
        guard let line = lines[id], !line.isHidden, let edge = world.edges[id] else { return }
        guard let start = positions[edge.from], let end = positions[edge.to] else { return }
        line.place(from: start, to: end)
    }

    /// Puts each label where the still layout keeps it, or above the bodies of its project's sessions in lively motion.
    func placeLabels() {
        let still = options.motion == .still
        labels.place({ [self] id in body(of: id) }, origin: { [labelOrigins] in still ? .some(labelOrigins[$0]) : nil }, scale: captionScale)
    }

    /// The frame of a project's label of a size, over the bodies of its sessions.
    private func labelFrame(_ label: ProjectLabelLayer.Label, _ size: CGSize, over bodies: [CGRect]) -> CGRect? {
        guard options.motion == .still else { return ClusterLabel.frame(size, over: bodies) }
        guard !bodies.isEmpty, let origin = labelOrigins[label.project] else { return nil }
        return CGRect(x: origin.x - size.width / 2, y: origin.y, width: size.width, height: size.height)
    }

    /// The box of a node's shape in the scene, never smaller than its hit area. Nil while it is off the graph.
    func body(of id: NodeID) -> CGRect? {
        guard let drawing = drawings[id], !drawing.isGone, let point = positions[id] else { return nil }
        return Footprint.body(of: drawing).offsetBy(dx: point.x, dy: point.y)
    }

    /// The box of everything the graph draws: shapes, names, captions and project labels. It reads the layout's
    /// latest positions, not the sprites, so a fit holds the graph even before a frame has drawn them.
    /// A thing that orbits also counts with the ring its link holds it on, so a fit holds as it turns.
    /// In still motion each node counts with the whole slot it keeps, so a caption that changes moves no fit.
    public func contentBounds() -> CGRect? {
        settle()
        let points = latestPoints()
        let rings = orbits.isEmpty ? [:] : Dictionary(layoutLinks.values.map { ($0.to, $0.length) }, uniquingKeysWith: { first, _ in first })
        var bodies: [NodeID: CGRect] = [:]
        var frames: [CGRect] = []
        for (id, drawing) in drawings where !drawing.isGone {
            guard let point = points[id] else { continue }
            let footprint = slot(of: id) ?? footprints.footprint(drawing, captionScale: captionScale)
            bodies[id] = Footprint.body(of: drawing).offsetBy(dx: point.x, dy: point.y)
            frames.append(footprint.bounds.offsetBy(dx: point.x, dy: point.y))
            if let ring = orbitRing(id, footprint, points, radius: rings[id]) { frames.append(ring) }
        }
        for label in projectLabels() {
            let size = footprints.label(label.drawn(options).lines, scale: captionScale)
            if let box = labelFrame(label, size, over: label.members.compactMap { bodies[$0] }) { frames.append(box) }
        }
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    /// The slot a node keeps in still motion, or nil in lively motion.
    private func slot(of id: NodeID) -> Footprint? {
        options.motion == .still ? layoutNodes[id]?.footprint : nil
    }

    /// The layout's latest positions, before a frame has read them.
    private func latestPoints() -> [NodeID: CGPoint] {
        let frame = layout.current()
        var points = positions
        for (index, id) in frame.ids.enumerated() where index < frame.points.count {
            points[id] = CGPoint(x: CGFloat(frame.points[index].x), y: CGFloat(frame.points[index].y))
        }
        return points
    }

    /// The box of the ring an orbiting thing turns on around its owner, its footprint at the ring's edge. Nil when it rests.
    /// A thing pushed past its ring counts where it is, and the held fit follows it if it slides under the chrome.
    private func orbitRing(_ id: NodeID, _ footprint: Footprint, _ points: [NodeID: CGPoint], radius: Double?) -> CGRect? {
        guard let owner = orbits[id], let center = points[owner], let radius else { return nil }
        let box = footprint.bounds
        let reach = CGFloat(radius) + max(abs(box.minX), abs(box.maxX), abs(box.minY), abs(box.maxY))
        return CGRect(x: center.x - reach, y: center.y - reach, width: 2 * reach, height: 2 * reach)
    }

    /// Every shape and every piece of text on the graph, as it draws now, in the scene's space.
    public func marks() -> [GraphMark] {
        settle()
        var marks: [GraphMark] = []
        for (id, sprite) in sprites {
            guard let drawing = drawings[id], !drawing.isGone else { continue }
            marks += nodeMarks(id, sprite, drawing)
        }
        marks += labels.frames().map { GraphMark(kind: .project, project: $0.project, frame: $0.frame) }
        return marks
    }

    /// The frame of every mark in the space of the view that shows the scene, with the origin at the top left,
    /// for the overlays that must not cover the graph, such as the node cards.
    public func marksInView() -> [CGRect] {
        guard let view else { return [] }
        settle()
        let stamp = MarksStamp(passes: work.passes, layout: layoutVersion, text: work.textPasses, sharp: work.sharpened, pose: rig.pose, size: size)
        if let kept = marksKept, kept.stamp == stamp, !timeline.isActive { return kept.frames }
        let frames = viewFrames(of: marks(), in: view)
        marksKept = (stamp, frames)
        return frames
    }

    private func viewFrames(of marks: [GraphMark], in view: SKView) -> [CGRect] {
        marks.map { mark in
            let a = convertPoint(toView: CGPoint(x: mark.frame.minX, y: mark.frame.minY))
            let b = convertPoint(toView: CGPoint(x: mark.frame.maxX, y: mark.frame.maxY))
            let ys = view.isFlipped ? (a.y, b.y) : (view.bounds.height - a.y, view.bounds.height - b.y)
            return CGRect(x: min(a.x, b.x), y: min(ys.0, ys.1), width: abs(b.x - a.x), height: abs(ys.1 - ys.0))
        }
    }

    private func nodeMarks(_ id: NodeID, _ sprite: NodeSprite, _ drawing: NodeDrawing) -> [GraphMark] {
        let scale = sprite.xScale
        let place = { (rect: CGRect) in
            CGRect(x: sprite.position.x + rect.minX * scale, y: sprite.position.y + rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
        }
        var marks = [GraphMark(kind: .shape, node: id, frame: place(Footprint.body(of: drawing)))]
        let text = sprite.textFrames
        if let line = drawing.name, let radius = drawing.nameRadius {
            marks.append(GraphMark(kind: .name, node: id, frame: place(footprints.nameArc(line, radius: radius))))
        } else if let name = text.name {
            marks.append(GraphMark(kind: .name, node: id, frame: place(name)))
        }
        if let block = text.captions { marks.append(GraphMark(kind: .captions, node: id, frame: place(block))) }
        return marks
    }

    /// The scene needs frames while anything moves or waits: a timed change, the layout, a turning dot or a
    /// breathing glow, patches not drawn yet, a camera that has not come to rest, textures still to sharpen.
    func wantsFrames(_ frame: LayoutFrame) -> Bool {
        timeline.isActive || !frame.asleep || awaitingLayout || !animating.isEmpty || !debt.isEmpty || rest.isMoving || !blurred.isEmpty
    }

    /// While the gate is closed, captions still count time. A timer draws the sessions again, and opens the gate
    /// only when a caption changed. A scene no window shows keeps no timer: its first frame after catches up.
    func scheduleRefresh() {
        guard refreshTimer == nil, isVisible, !rests else { return }
        let interval = drawings.values.contains { $0.wait != nil } ? 1.0 : 15.0
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshTimer = nil
                if self.refresh() { self.open() }
                if !self.gate.isOpen { self.scheduleRefresh() }
            }
        }
    }

    /// The camera follows a node, as the UI chart asks.
    func follow() {
        guard let followed, let point = positions[followed], !timeline.isRunning(AnimationKey.camera) else { return }
        rig.set(CameraPose(center: point, zoom: rig.pose.zoom))
    }
}
