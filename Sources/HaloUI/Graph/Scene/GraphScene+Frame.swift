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

    /// The box of each node, for the project labels.
    func boxes() -> [NodeID: CGRect] {
        var boxes: [NodeID: CGRect] = [:]
        for (id, drawing) in drawings where !drawing.isGone {
            guard let point = positions[id] else { continue }
            let radius = CGFloat(drawing.radius) + NodeSprite.gap
            boxes[id] = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
        }
        return boxes
    }

    /// The box of the whole graph, with room for the captions under each node.
    public func contentBounds() -> CGRect? {
        let all = boxes().values
        guard let first = all.first else { return nil }
        let box = all.dropFirst().reduce(first) { $0.union($1) }
        let captions = CGFloat(3 * TypeScale.caption + 30)
        return CGRect(x: box.minX, y: box.minY - captions, width: box.width, height: box.height + captions + 40)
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
