import HaloKit
import SpriteKit

/// The sprites of one node: glow, body, state dot, name, captions and badge.
@MainActor final class NodeSprite: SKNode {
    let id: NodeID
    private(set) var drawing: NodeDrawing?
    private let glow = SKSpriteNode()
    private let softDot = SKSpriteNode()
    private let body = SKSpriteNode()
    private let dot = SKSpriteNode()
    let label = SKSpriteNode()
    let captions = SKNode()
    private let badge = SKSpriteNode()
    private var bars: [SKSpriteNode] = []
    /// Extra glow while a delivered message arrives, 0...1.
    var arrival = 0.0 { didSet { updateGlow(breath: 1) } }
    /// Captions keep their on-screen size below zoom 1.
    var captionScale: CGFloat = 1 { didSet { captions.setScale(captionScale) } }
    /// How far the node has appeared, 0...1, and the project filter's share. The node draws at their product.
    var presence: CGFloat = 1 { didSet { alpha = presence * dimming } }
    var dimming: CGFloat = 1 { didSet { alpha = presence * dimming } }

    init(id: NodeID) {
        self.id = id
        super.init()
        for (sprite, depth) in [(glow, -2.0), (softDot, 0.5), (body, 0), (dot, 1), (label, 2), (badge, 3)] {
            sprite.zPosition = depth
            addChild(sprite)
        }
        captions.zPosition = 10
        addChild(captions)
        glow.colorBlendFactor = 1
        softDot.alpha = ShapeDetail.softDotOpacity
    }

    required init?(coder: NSCoder) { nil }

    /// Far out, a node too small on screen to read draws its shape alone (GraphScene.applyDetail).
    private(set) var isTiny = false
    /// How much finer than the screen scale its textures draw: what the zoom asked when it last drew them.
    private(set) var sharpness: CGFloat = 1

    func show(_ next: NodeDrawing, store: TextureStore) {
        guard next != drawing else { return }
        drawing = next
        render(next, store)
    }

    func setTiny(_ tiny: Bool, store: TextureStore) {
        guard tiny != isTiny else { return }
        isTiny = tiny
        if let drawing { render(drawing, store) }
    }

    /// Draws its textures again at another sharpness. True when it drew.
    @discardableResult
    func sharpen(to next: CGFloat, store: TextureStore) -> Bool {
        guard next != sharpness else { return false }
        sharpness = next
        if let drawing { render(drawing, store) }
        return true
    }

    /// Pixels per point of the name as it draws now, or nil when it shows none.
    var nameDensity: CGFloat? {
        guard !label.isHidden, let texture = label.texture, label.size.width > 0 else { return nil }
        return texture.size().width / label.size.width
    }

    private func render(_ next: NodeDrawing, _ store: TextureStore) {
        store.sharpness = sharpness
        defer { store.sharpness = 1 }
        showBody(next, store)
        showAccessibility(next, store)
        guard !isTiny else { return hideDetail() }
        captions.isHidden = false
        showGlow(next, store)
        showDot(next, store)
        showName(next, store)
        showCaptions(next, store)
        showBadge(next, store)
        showBars(next, store)
    }

    private func hideDetail() {
        for part in [glow, softDot, dot, label, badge] + bars { part.isHidden = true }
        captions.isHidden = true
    }

    private func set(_ sprite: SKSpriteNode, _ sized: Sized?) {
        sprite.isHidden = sized == nil
        guard let sized else { return }
        sprite.texture = sized.texture
        sprite.size = sized.size
    }

    private func showBody(_ drawing: NodeDrawing, _ store: TextureStore) {
        switch drawing.shape {
        case .session, .sleeping, .dormant:
            set(body, store.sessionBody(drawing))
            body.alpha = 1
        default:
            set(body, store.shape(drawing))
            body.alpha = drawing.bodyOpacity
        }
    }

    private func showGlow(_ drawing: NodeDrawing, _ store: TextureStore) {
        guard drawing.glow > 0, let tones = drawing.tones else {
            glow.isHidden = true
            return
        }
        let isSession = drawing.shape == .session || drawing.shape == .sleeping
        let geometry = SessionGeometry(ringRadius: drawing.radius)
        let radius = isSession ? geometry.glowRadius : drawing.radius * ShapeDetail.subagentGlow
        set(glow, store.glow(radius: radius, blur: isSession ? geometry.glowBlur : SessionGeometry(ringRadius: 12).glowBlur))
        glow.color = tones.light.mix(tones.deep, ShapeMetrics.glowMix).nsColor
        updateGlow(breath: 1)
    }

    var glowAlpha: Double { glow.isHidden ? 0 : Double(glow.alpha) }

    /// Sets the glow opacity. `breath` scales it while the needs-you glow breathes.
    func updateGlow(breath: Double) {
        guard let drawing else { return }
        glow.alpha = CGFloat(min(1, drawing.glow * breath + arrival * (1 - drawing.glow)))
    }

    private func showDot(_ drawing: NodeDrawing, _ store: TextureStore) {
        guard let style = drawing.dot, drawing.shape == .session || drawing.shape == .sleeping else {
            dot.isHidden = true
            softDot.isHidden = true
            return
        }
        let geometry = SessionGeometry(ringRadius: drawing.radius)
        let radius = geometry.dotRadius * style.scale
        let seat = polar(geometry.ringRadius, SessionGeometry.gapCenter)
        dot.position = seat
        softDot.position = seat
        set(dot, style == .working ? store.spectrum(radius: radius) : store.dot(radius: radius, tone: Self.tone(style)))
        softDot.isHidden = style != .working
        if style == .working { set(softDot, store.softSpectrum(radius: geometry.dotRadius * DotStyle.workingHalo)) }
    }

    static func tone(_ style: DotStyle) -> Tone {
        switch style {
        case .working: Tokens.State.working[1]
        case .needsYou: Tokens.State.needsYou
        case .error: Tokens.State.error
        case .idle: Tokens.State.idle
        }
    }

    private func showName(_ drawing: NodeDrawing, _ store: TextureStore) {
        guard let line = drawing.name else {
            label.isHidden = true
            return
        }
        if let radius = drawing.nameRadius {
            set(label, store.curvedName(line, radius: radius))
            label.position = .zero
        } else {
            set(label, store.name(line))
            label.position = CGPoint(x: 0, y: NodeText.nameCenter(drawing, height: label.size.height))
        }
    }

    /// Where the first caption line starts, under the name or under the shape.
    private func captionTop(_ drawing: NodeDrawing) -> CGFloat {
        let straight = drawing.nameRadius == nil && !label.isHidden
        return NodeText.captionTop(drawing, nameHeight: straight ? label.size.height : nil)
    }

    private func showCaptions(_ drawing: NodeDrawing, _ store: TextureStore) {
        captions.removeAllChildren()
        let sized = drawing.captions.compactMap { store.caption($0) }
        let centers = NodeText.lines(sized.map(\.size.height)).centers
        for (line, center) in zip(sized, centers) {
            let sprite = SKSpriteNode(texture: line.texture, size: line.size)
            sprite.position = CGPoint(x: 0, y: center)
            captions.addChild(sprite)
        }
        captions.position = CGPoint(x: 0, y: captionTop(drawing))
    }

    /// The frames of the straight name and of the caption block, in the sprite's own space, as they draw now.
    var textFrames: (name: CGRect?, captions: CGRect?) {
        let name = label.isHidden || drawing?.nameRadius != nil ? nil : label.frame
        let block = captions.isHidden || captions.children.isEmpty ? nil : captions.calculateAccumulatedFrame()
        return (name, block)
    }

    private func showBadge(_ drawing: NodeDrawing, _ store: TextureStore) {
        badge.isHidden = !drawing.badge
        guard drawing.badge else { return }
        set(badge, store.badge())
        badge.position = CGPoint(x: drawing.radius, y: drawing.radius)
    }

    /// Three bars inside a process. They move while it runs.
    private func showBars(_ drawing: NodeDrawing, _ store: TextureStore) {
        let wanted = drawing.shape == .process ? 3 : 0
        while bars.count < wanted {
            let bar = SKSpriteNode(texture: store.plain(), color: Tokens.Node.mark.nsColor, size: .zero)
            bar.colorBlendFactor = 1
            bar.zPosition = 1
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bars.append(bar)
            addChild(bar)
        }
        while bars.count > wanted { bars.removeLast().removeFromParent() }
        for bar in bars { bar.isHidden = false }
        placeBars(phase: 0)
    }

    private func placeBars(phase: Double) {
        guard let drawing else { return }
        let side = drawing.radius * 2
        let shape = ShapeDetail.processBars
        let width = side * shape.width
        for (index, bar) in bars.enumerated() {
            let wave = drawing.animates ? shape.wave * sin(phase + Double(index) * 2) : 0
            bar.size = CGSize(width: width, height: side / 2 * (shape.heights[index] + wave))
            bar.position = CGPoint(x: (Double(index) - 1) * width * shape.step, y: -side / 4)
        }
    }

    /// The continuous motion of this frame: the spectrum turns, the needs-you glow breathes, process bars run.
    func tick(_ time: TimeInterval) {
        guard let drawing, drawing.animates else { return }
        let turn = -2 * Double.pi * time / Motion.spectrumTurn
        dot.zRotation = turn
        softDot.zRotation = turn
        if drawing.dot == .needsYou { updateGlow(breath: Self.breath(time) / DotStyle.needsYou.glowOpacity) }
        if drawing.shape == .process { placeBars(phase: time * ShapeDetail.processBars.speed) }
    }

    /// The needs-you glow: between 0.24 and 0.40 every 2.4 s.
    static func breath(_ time: TimeInterval) -> Double {
        let range = Motion.breathRange
        let wave = 0.5 - 0.5 * cos(2 * .pi * time / Motion.breathPeriod)
        return range.lowerBound + (range.upperBound - range.lowerBound) * wave
    }
}
