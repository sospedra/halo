import HaloKit
import SpriteKit

/// The one fragment shader of every line: the pattern, the color from sender to receiver, and the swell.
/// The swell's position, sigma and gain are per-line attributes, so all lines share the shader and batch.
@MainActor enum LineShader {
    static let source = """
    void main() {
        float len = a_geometry.x;
        float width = a_geometry.y;
        float height = a_geometry.z;
        float x = v_tex_coord.x;
        float y = (v_tex_coord.y - 0.5) * height;
        float d = (x - a_swell.x) / max(a_swell.z, 0.0001);
        float bulge = a_swell.y * exp(-0.5 * d * d);
        float halfWidth = 0.5 * (width + bulge);
        float cover = clamp(halfWidth + 0.5 - abs(y), 0.0, 1.0);
        float along = x * len;
        float period = a_style.y + a_style.z;
        float on = 1.0;
        if (a_style.x > 0.5) { on = step(mod(along, period), a_style.y); }
        if (bulge > 0.05) { on = 1.0; }
        vec4 tone = mix(a_start, a_end, x);
        float halo = a_swell.y > 0.0 ? (bulge / a_swell.y) * exp(-abs(y) / (1.5 + bulge)) * 0.6 : 0.0;
        float alpha = clamp(tone.a * (a_geometry.w + a_swell.w) * cover * on + halo * a_glow.a, 0.0, 1.0);
        vec3 rgb = mix(tone.rgb, a_glow.rgb, clamp(halo * 1.5, 0.0, 1.0));
        gl_FragColor = vec4(rgb * alpha, alpha);
    }
    """

    static let shader: SKShader = {
        let shader = SKShader(source: source)
        shader.attributes = [
            SKAttribute(name: "a_geometry", type: .vectorFloat4),
            SKAttribute(name: "a_swell", type: .vectorFloat4),
            SKAttribute(name: "a_style", type: .vectorFloat4),
            SKAttribute(name: "a_start", type: .vectorFloat4),
            SKAttribute(name: "a_end", type: .vectorFloat4),
            SKAttribute(name: "a_glow", type: .vectorFloat4),
        ]
        return shader
    }()
}

/// One line between two nodes. A talks line bows through a warp of its sprite.
@MainActor final class LineSprite: SKSpriteNode {
    let id: EdgeID
    private(set) var drawing: LineDrawing?
    /// The tone of the sender's glow, as the line last drew it.
    private(set) var sender: Tone?
    /// How much finer than the screen scale its marks draw.
    private(set) var sharpness: CGFloat = 1
    private(set) var length: CGFloat = 0
    /// The swell: where the bulge is along the line, 0...1, and how much width it adds.
    private(set) var swell = (position: 0.0, gain: 0.0)
    private var brighten = 0.0
    private let badge = SKSpriteNode()
    private let arrow = SKSpriteNode()
    private let note = SKSpriteNode()
    private var bowShape: (length: CGFloat, bow: Double) = (0, 0)

    init(id: EdgeID, texture: SKTexture) {
        self.id = id
        super.init(texture: texture, color: .clear, size: CGSize(width: 1, height: LineMetrics.spriteHeight))
        shader = LineShader.shader
        for child in [badge, arrow, note] {
            child.zPosition = 1
            child.isHidden = true
            addChild(child)
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Draws its marks again at another sharpness, when it has any.
    func sharpen(to next: CGFloat, store: TextureStore) {
        sharpness = next
        guard let drawing, let sender, drawing.note != nil || drawing.arrow || drawing.badge else { return }
        show(drawing, sender: sender, store: store)
    }

    func show(_ next: LineDrawing, sender: Tone, store: TextureStore) {
        store.sharpness = sharpness
        defer { store.sharpness = 1 }
        drawing = next
        self.sender = sender
        setValue(SKAttributeValue(vectorFloat4: Self.vector(next.start)), forAttribute: "a_start")
        setValue(SKAttributeValue(vectorFloat4: Self.vector(next.end)), forAttribute: "a_end")
        setValue(SKAttributeValue(vectorFloat4: Self.vector(sender)), forAttribute: "a_glow")
        setValue(SKAttributeValue(vectorFloat4: Self.style(next.pattern)), forAttribute: "a_style")
        badge.isHidden = !next.badge
        if next.badge, let sized = store.badge() {
            badge.texture = sized.texture
            badge.size = sized.size
        }
        showNote(next, store)
        updateGeometry()
        updateSwell()
    }

    private func showNote(_ drawing: LineDrawing, _ store: TextureStore) {
        arrow.isHidden = !drawing.arrow
        if drawing.arrow, let sized = store.arrow(tone: drawing.end.opacity(drawing.opacity)) {
            arrow.texture = sized.texture
            arrow.size = sized.size
        }
        let text = drawing.note.map { CaptionLine([TextRun($0, Tokens.Text.secondary)], .ui(TypeScale.caption, .regular)) }
        note.isHidden = text == nil
        guard let text, let sized = store.caption(text) else { return }
        note.texture = sized.texture
        note.size = sized.size
    }

    static func vector(_ tone: Tone) -> SIMD4<Float> {
        SIMD4(Float(tone.red), Float(tone.green), Float(tone.blue), Float(tone.alpha))
    }

    static func style(_ pattern: LineDrawing.Pattern) -> SIMD4<Float> {
        switch pattern {
        case .solid: SIMD4(0, 1, 0, 0)
        case .dotted: SIMD4(1, Float(LineMetrics.dotted.on), Float(LineMetrics.dotted.off), 0)
        case .dashed: SIMD4(1, Float(LineMetrics.dashed.on), Float(LineMetrics.dashed.off), 0)
        }
    }

    /// Sets the swell. A gain of zero draws none. With Reduce Motion, `brighten` lights the whole line instead.
    func setSwell(position: Double, gain: Double, brighten: Double = 0) {
        swell = (position, gain)
        self.brighten = brighten
        updateSwell()
    }

    private func updateSwell() {
        let value = SIMD4(Float(swell.position), Float(swell.gain), Float(LineMetrics.swellSigma), Float(brighten))
        setValue(SKAttributeValue(vectorFloat4: value), forAttribute: "a_swell")
    }

    private func updateGeometry() {
        guard let drawing else { return }
        let value = SIMD4(Float(length), Float(drawing.width), Float(LineMetrics.spriteHeight), Float(drawing.opacity))
        setValue(SKAttributeValue(vectorFloat4: value), forAttribute: "a_geometry")
    }

    /// Places the line between two points. Lines run center to center, under the nodes.
    func place(from start: CGPoint, to end: CGPoint) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let newLength = max(1, (dx * dx + dy * dy).squareRoot())
        position = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        zRotation = atan2(dy, dx)
        size = CGSize(width: newLength, height: LineMetrics.spriteHeight)
        if abs(newLength - length) > 0.25 {
            length = newLength
            updateGeometry()
        }
        bend()
        placeMarks()
    }

    /// The middle of the drawn line, in the sprite's own space.
    var middle: CGPoint { CGPoint(x: 0, y: CGFloat(drawing?.bow ?? 0) * length) }

    private func placeMarks() {
        badge.position = middle
        note.position = CGPoint(x: middle.x, y: middle.y + note.size.height / 2 + ShapeDetail.noteLift)
        note.zRotation = -zRotation
        arrow.position = CGPoint(x: length / 2 - CGFloat(LineMetrics.arrowLength), y: 0)
    }

    /// A talks line bows by 12% of its length, to the left of the sender's view.
    private func bend() {
        let bow = drawing?.bow ?? 0
        guard bow > 0 else {
            warpGeometry = nil
            return
        }
        guard abs(bowShape.length - length) > 0.5 || bowShape.bow != bow else { return }
        bowShape = (length, bow)
        warpGeometry = Self.warp(bow: bow, length: length)
    }

    static let warpColumns = 12

    static func warp(bow: Double, length: CGFloat) -> SKWarpGeometryGrid {
        let columns = warpColumns
        var source: [SIMD2<Float>] = []
        var destination: [SIMD2<Float>] = []
        let lift = Float(4 * bow * Double(length) / LineMetrics.spriteHeight)
        for row in 0...1 {
            for column in 0...columns {
                let t = Float(column) / Float(columns)
                source.append(SIMD2(t, Float(row)))
                destination.append(SIMD2(t, Float(row) + lift * t * (1 - t)))
            }
        }
        return SKWarpGeometryGrid(columns: columns, rows: 1, sourcePositions: source, destinationPositions: destination)
    }
}
