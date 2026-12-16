import HaloKit
import SpriteKit

/// What the pointer is doing.
enum Gesture {
    case none
    case pan(last: CGPoint)
    case drag(NodeID, moved: Bool)
}

extension GraphScene {
    // MARK: - Camera

    /// Fits the whole graph in the window. With Reduce Motion, or unanimated, it jumps.
    public func fit(animated: Bool = true) {
        guard let bounds = contentBounds() else { return }
        move(to: CameraPose.fit(bounds, in: size), animated: animated)
    }

    /// Zooms to a node and what it owns.
    public func zoom(to id: NodeID, animated: Bool = true) {
        let owned = world.edges.values.filter { $0.from == id && $0.kind == .owns }.map(\.to)
        let boxes = boxes()
        let parts = ([id] + owned).compactMap { boxes[$0] }
        guard let first = parts.first else { return }
        let box = parts.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -ShapeDetail.zoomMargin, dy: -ShapeDetail.zoomMargin)
        var pose = CameraPose.fit(box, in: size)
        pose.zoom = CameraPose.clamp(min(box.width > 0 ? size.width / box.width : 1, Metrics.zoomRange.upperBound))
        move(to: pose, animated: animated)
    }

    /// Keeps a node in the middle of the window as it moves. nil stops following.
    public func follow(_ id: NodeID?) {
        followed = id
        open()
    }

    /// Eases the camera to a pose in 350 ms, or jumps with Reduce Motion.
    public func move(to target: CameraPose, animated: Bool = true) {
        let before = rig.pose.zoom
        layoutZoom = target.zoom
        syncLayout()
        guard animated, !options.reduceMotion else {
            rig.set(target)
            zoomChanged(from: before)
            return
        }
        let start = rig.pose
        let ease = Tween(Motion.camera) { [weak self] progress in self?.rig.set(start.interpolated(to: target, progress)) }
        timeline.run(AnimationKey.camera, ease.then { [weak self] in self?.zoomChanged(from: before) })
        open()
    }

    /// Captions show or hide at zoom 0.6 and 1.25, and keep their size below zoom 1.
    /// The layout keeps room for them at their new size.
    func zoomChanged(from before: CGFloat) {
        let after = rig.pose.zoom
        layoutZoom = nil
        for sprite in sprites.values { sprite.captionScale = captionScale }
        labels.place(boxes(), scale: captionScale)
        if Self.drawsDifferently(before, after) { redraw(changed: true) }
        syncLayout()
        open()
    }

    /// Two zooms draw different nodes when a caption mark lies between them, or names draw at another size.
    static func drawsDifferently(_ a: CGFloat, _ b: CGFloat) -> Bool {
        let marks = [Metrics.captionZoom, Metrics.detailZoom]
        return marks.contains { (a < $0) != (b < $0) } || NameRoom.scale(zoom: a) != NameRoom.scale(zoom: b)
    }

    // MARK: - Pointer

    /// The node under a point of the scene. Every node has a hit area of 28 pt or more on screen, at any zoom.
    public func node(at point: CGPoint) -> NodeID? {
        var best: (id: NodeID, distance: CGFloat)?
        let least = Metrics.hitArea / 2 / rig.pose.zoom
        for (id, drawing) in drawings where !drawing.isGone {
            guard let center = positions[id] else { continue }
            let distance = hypot(point.x - center.x, point.y - center.y)
            guard distance <= max(CGFloat(drawing.hitRadius), least), distance < (best?.distance ?? .infinity) else { continue }
            best = (id, distance)
        }
        return best?.id
    }

    override public func mouseDown(with event: NSEvent) {
        let point = event.location(in: self)
        guard let id = node(at: point) else {
            gesture = .pan(last: event.locationInWindow)
            return
        }
        if event.modifierFlags.contains(.option) {
            onReference?(id)
            return
        }
        gesture = .drag(id, moved: false)
        if event.clickCount == 2 { doubleClick(id) }
    }

    /// A double click frees a pinned node, else zooms to the node and what it owns.
    func doubleClick(_ id: NodeID) {
        gesture = .none
        if layout.isPinned(id) {
            layout.free(id)
            awaitingLayout = true
            open()
        } else {
            zoom(to: id)
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        switch gesture {
        case .pan(let last):
            let now = event.locationInWindow
            rig.set(rig.pose.panned(by: CGVector(dx: now.x - last.x, dy: now.y - last.y)))
            gesture = .pan(last: now)
            open()
        case .drag(let id, _):
            layout.pin(id, at: event.location(in: self), dragging: true)
            gesture = .drag(id, moved: true)
            awaitingLayout = true
            open()
        case .none:
            break
        }
    }

    /// A drag pins the node where it is dropped. A click without a drag selects it.
    override public func mouseUp(with event: NSEvent) {
        if case .drag(let id, let moved) = gesture {
            if moved {
                layout.pin(id, at: event.location(in: self), dragging: false)
            } else {
                onSelect?(id)
            }
        } else if case .pan = gesture {
            onSelect?(nil)
        }
        gesture = .none
    }

    override public func rightMouseDown(with event: NSEvent) {
        guard let id = node(at: event.location(in: self)) else { return }
        onMenu?(id, event)
    }

    override public func mouseMoved(with event: NSEvent) {
        let id = node(at: event.location(in: self))
        guard id != hovered else { return }
        hovered = id
        redraw(changed: true)
        let delay = Motion.hoverDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hovered == id else { return }
                self.onHover?(id)
            }
        }
    }

    /// A trackpad scroll pans. A mouse wheel zooms around the pointer.
    override public func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas {
            rig.set(rig.pose.panned(by: CGVector(dx: event.scrollingDeltaX, dy: -event.scrollingDeltaY)))
            open()
        } else {
            zoom(by: 1 + event.scrollingDeltaY * ShapeDetail.wheelZoom, at: event.location(in: self))
        }
    }

    override public func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: event.location(in: self))
    }

    /// Zooms around a point of the scene, between 0.25 and 4.
    public func zoom(by factor: CGFloat, at point: CGPoint) {
        let before = rig.pose.zoom
        rig.set(rig.pose.zoomed(by: factor, around: point))
        zoomChanged(from: before)
    }
}
