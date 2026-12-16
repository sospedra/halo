import HaloKit
import SpriteKit

extension GraphScene {
    /// One frame: the timeline, the layout buffer once, the motion of the nodes, then the gate.
    override public func update(_ currentTime: TimeInterval) {
        frameCount += 1
        timeline.step(to: currentTime)
        let frame = layout.current()
        if frame.version != layoutVersion {
            layoutVersion = frame.version
            awaitingLayout = false
            read(frame)
        }
        for sprite in animating { sprite.tick(currentTime) }
        gate.set(open: wantsFrames(frame))
        if !gate.isOpen { scheduleRefresh() }
    }

    /// Reads the positions of one layout frame and moves everything that hangs on them.
    func read(_ frame: LayoutFrame) {
        for (index, id) in frame.ids.enumerated() where index < frame.points.count {
            positions[id] = CGPoint(x: CGFloat(frame.points[index].x), y: CGFloat(frame.points[index].y))
        }
        placeNodes()
    }

    func placeNodes() {
        for (id, sprite) in sprites {
            if let point = positions[id] { sprite.position = point }
        }
        for (id, line) in lines {
            guard let edge = world.edges[id], let start = positions[edge.from], let end = positions[edge.to] else { continue }
            line.place(from: start, to: end)
        }
        fields.place(positions)
        labels.place(boxes(), scale: captionScale)
        follow()
    }

    /// The box of each node's shape in the scene, never smaller than its hit area.
    func boxes() -> [NodeID: CGRect] {
        var boxes: [NodeID: CGRect] = [:]
        for (id, drawing) in drawings where !drawing.isGone {
            guard let point = positions[id] else { continue }
            boxes[id] = Footprint.body(of: drawing).offsetBy(dx: point.x, dy: point.y)
        }
        return boxes
    }

    /// The box of everything the graph draws: shapes, names, captions and project labels. It reads the layout's
    /// latest positions, not the sprites, so a fit holds the graph even before a frame has drawn them.
    public func contentBounds() -> CGRect? {
        let frame = layout.current()
        var points = positions
        for (index, id) in frame.ids.enumerated() where index < frame.points.count {
            points[id] = CGPoint(x: CGFloat(frame.points[index].x), y: CGFloat(frame.points[index].y))
        }
        var bodies: [NodeID: CGRect] = [:]
        var frames: [CGRect] = []
        for (id, drawing) in drawings where !drawing.isGone {
            guard let point = points[id] else { continue }
            let footprint = footprints.footprint(drawing, captionScale: captionScale)
            bodies[id] = footprint.body.offsetBy(dx: point.x, dy: point.y)
            frames.append(footprint.bounds.offsetBy(dx: point.x, dy: point.y))
        }
        for label in projectLabels() {
            let size = footprints.label(label.lines, scale: captionScale)
            if let box = ClusterLabel.frame(size, over: label.members.compactMap { bodies[$0] }) { frames.append(box) }
        }
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Every shape and every piece of text on the graph, as it draws now, in the scene's space.
    public func marks() -> [GraphMark] {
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
        return marks().map { mark in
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

    /// The scene needs frames while anything moves: a timed change, the layout, a turning dot or a breathing glow.
    func wantsFrames(_ frame: LayoutFrame) -> Bool {
        timeline.isActive || !frame.asleep || awaitingLayout || !animating.isEmpty
    }

    /// While the gate is closed, captions still count time. A timer reopens it only when a caption would change.
    func scheduleRefresh() {
        guard refreshTimer == nil else { return }
        let interval = drawings.values.contains { $0.wait != nil } ? 1.0 : 15.0
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshTimer = nil
                self?.redraw(changed: false)
                if self?.gate.isOpen == false { self?.scheduleRefresh() }
            }
        }
    }

    /// The camera follows a node, as the UI chart asks.
    func follow() {
        guard let followed, let point = positions[followed], !timeline.isRunning(AnimationKey.camera) else { return }
        rig.set(CameraPose(center: point, zoom: rig.pose.zoom))
    }
}
