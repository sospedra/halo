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

    /// Fits the whole graph in the space the chrome leaves, and holds that fit: when the layout comes to rest,
    /// or the graph slides under the chrome, the camera fits again. Any other camera move lets the fit go.
    public func fit(clearOf chrome: GraphChrome, animated: Bool = true) {
        heldFit = chrome
        refit(animated: animated)
    }

    /// Fits again in the held space, when that moves the camera.
    func refit(animated: Bool) {
        guard let chrome = heldFit, let bounds = contentBounds() else { return }
        let target = CameraPose.fit(bounds, into: chrome.free(in: size), of: size)
        guard !Self.near(target, rig.pose) else { return }
        ease(to: target, animated: animated)
    }

    static func near(_ a: CameraPose, _ b: CameraPose) -> Bool {
        abs(a.zoom - b.zoom) < 0.001 && hypot(a.center.x - b.center.x, a.center.y - b.center.y) < 0.5
    }

    /// While a fit holds: once the layout comes to rest it fits again, and a graph that slid under the chrome
    /// fits again at once, a quarter second apart at most, never while the camera eases.
    func holdFit(_ frame: LayoutFrame) {
        let settled = layoutCooling && !frame.cooling
        layoutCooling = frame.cooling
        guard let chrome = heldFit, !timeline.isRunning(AnimationKey.camera) else { return }
        if settled { return refit(animated: true) }
        guard boundsChanged, frameCount - fitLooked >= Self.fitLookFrames else { return }
        fitLooked = frameCount
        boundsChanged = false
        if let bounds = contentBounds(), !chrome.free(in: size).insetBy(dx: -1, dy: -1).contains(viewRect(of: bounds)) {
            refit(animated: true)
        }
    }

    static let fitLookFrames = 15

    /// A rectangle of the scene in view points from the top left.
    func viewRect(of rect: CGRect) -> CGRect {
        let pose = rig.pose
        let minX = (rect.minX - pose.center.x) * pose.zoom + size.width / 2
        let minY = size.height / 2 - (rect.maxY - pose.center.y) * pose.zoom
        return CGRect(x: minX, y: minY, width: rect.width * pose.zoom, height: rect.height * pose.zoom)
    }

    /// Zooms to a node and what it owns.
    public func zoom(to id: NodeID, animated: Bool = true) {
        settle()
        let owned = (index.lines[id] ?? []).compactMap { world.edges[$0] }.filter { $0.from == id && $0.kind == .owns }.map(\.to)
        let parts = ([id] + owned).compactMap { body(of: $0) }
        guard let first = parts.first else { return }
        let box = parts.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -ShapeDetail.zoomMargin, dy: -ShapeDetail.zoomMargin)
        var pose = CameraPose.fit(box, in: size)
        pose.zoom = CameraPose.clamp(min(box.width > 0 ? size.width / box.width : 1, Metrics.zoomRange.upperBound))
        move(to: pose, animated: animated)
    }

    /// Keeps a node in the middle of the window as it moves. nil stops following.
    public func follow(_ id: NodeID?) {
        followed = id
        if id != nil { heldFit = nil }
        open()
    }

    /// Eases the camera to a pose in 350 ms, or jumps with Reduce Motion.
    public func move(to target: CameraPose, animated: Bool = true) {
        heldFit = nil
        ease(to: target, animated: animated)
    }

    func ease(to target: CameraPose, animated: Bool) {
        layoutZoom = target.zoom
        reserveText()
        guard animated, !options.reduceMotion, isVisible else {
            rig.set(target)
            settleCamera()
            return
        }
        let start = rig.pose
        let ease = Tween(Motion.camera) { [weak self] progress in self?.rig.set(start.interpolated(to: target, progress)) }
        timeline.run(AnimationKey.camera, ease.then { [weak self] in self?.settleCamera() })
        open()
    }

    /// A scroll, a pinch or a key moved the camera. The event does nothing else: the captions, the labels, the
    /// layout and the textures follow once the camera rests.
    func cameraMoved() {
        heldFit = nil
        rest.moved = true
        open()
    }

    /// The frame after the last camera event starts the wait. The frame that ends it settles the camera.
    func restCamera(at time: TimeInterval) {
        if rest.moved {
            rest.moved = false
            rest.restsAt = time + Motion.cameraRest
        }
        guard let restsAt = rest.restsAt, time >= restsAt, !timeline.isRunning(AnimationKey.camera) else { return }
        settleCamera()
    }

    /// The camera came to rest. After a zoom, the text takes its size. After any move, the sprites that came
    /// into view queue to draw sharp. A pan at one zoom costs no more than that queue.
    func settleCamera() {
        let before = rest.zoom
        rest = CameraRest(zoom: rig.pose.zoom, sharpness: rest.sharpness)
        layoutZoom = nil
        if before != rest.zoom { retext(from: before) }
        queueSharpening()
        boundsChanged = true
        open()
    }

    /// Captions and labels take their size at the new zoom, nodes draw again when a caption mark lies between
    /// the two zooms, and the lively layout keeps room for the text. Captions show or hide at zoom 0.6 and
    /// 1.25, and keep their size below zoom 1.
    private func retext(from before: CGFloat) {
        work.textPasses += 1
        if captionScale != max(Metrics.captionMinimumScale, 1 / before) {
            for sprite in sprites.values { sprite.captionScale = captionScale }
        }
        if Self.drawsDifferently(before, rest.zoom) { redrawForZoom() }
        applyDetail()
        syncLabels()
        reserveText()
    }

    /// Every node draws again for a zoom past a caption mark. In still motion no node moves for it, so they draw
    /// a few per frame. In lively motion the layout makes room for the new text, so they draw at once.
    private func redrawForZoom() {
        guard options.motion == .lively else { return redrawInTurns() }
        redrawEverything()
        flush()
    }

    /// Two zooms draw different nodes when a caption mark lies between them, or names draw at another size.
    static func drawsDifferently(_ a: CGFloat, _ b: CGFloat) -> Bool {
        let marks = [Metrics.captionZoom, Metrics.detailZoom]
        return marks.contains { (a < $0) != (b < $0) } || NameRoom.scale(zoom: a) != NameRoom.scale(zoom: b)
    }

    // MARK: - Pointer

    /// The node under a point of the scene. Every node has a hit area of 28 pt or more on screen, at any zoom.
    public func node(at point: CGPoint) -> NodeID? {
        settle()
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
            pan(by: CGVector(dx: now.x - last.x, dy: now.y - last.y))
            gesture = .pan(last: now)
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
        let before = hovered
        hovered = id
        redraw([before, id].compactMap { $0 })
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
            pan(by: CGVector(dx: event.scrollingDeltaX, dy: -event.scrollingDeltaY))
        } else {
            zoom(by: 1 + event.scrollingDeltaY * ShapeDetail.wheelZoom, at: event.location(in: self))
        }
    }

    override public func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: event.location(in: self))
    }

    /// Moves the sky by a distance in view points. Only the camera moves.
    public func pan(by delta: CGVector) {
        rig.set(rig.pose.panned(by: delta))
        cameraMoved()
    }

    /// Zooms around a point of the scene, between 0.25 and 4. Only the camera moves: the names and shapes
    /// draw sharp at the new zoom once it rests.
    public func zoom(by factor: CGFloat, at point: CGPoint) {
        rig.set(rig.pose.zoomed(by: factor, around: point))
        cameraMoved()
    }

    /// Shows the graph at its own size, zoom 1, around the middle of the window.
    public func actualSize(animated: Bool = true) {
        move(to: CameraPose(center: rig.pose.center, zoom: 1), animated: animated)
    }
}
