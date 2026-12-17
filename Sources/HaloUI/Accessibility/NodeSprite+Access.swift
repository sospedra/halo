import AppKit
import HaloKit
import SpriteKit

/// The focus ring and the symbol on the state dot, as two child sprites of a node.
extension NodeSprite {
    static let focusName = "halo.focus"
    static let symbolName = "halo.symbol"
    /// The ring draws over the body and under the badge. The symbol covers the dot.
    static let focusDepth: CGFloat = 2.5
    static let symbolDepth: CGFloat = 1.5

    func showAccessibility(_ drawing: NodeDrawing, _ store: TextureStore) {
        place(Self.focusName, drawing.focusRing.flatMap { store.focusRing(radius: $0) }, depth: Self.focusDepth)
        let symbol = symbolSprite(drawing, store)
        place(Self.symbolName, symbol?.sized, depth: Self.symbolDepth)
        childNode(withName: Self.symbolName)?.position = symbol?.seat ?? .zero
    }

    /// Shows a named child sprite with a texture, or hides it.
    private func place(_ name: String, _ sized: Sized?, depth: CGFloat) {
        let existing = childNode(withName: name) as? SKSpriteNode
        guard let sized else {
            existing?.isHidden = true
            return
        }
        let sprite = existing ?? addSprite(name, depth: depth)
        sprite.isHidden = false
        sprite.texture = sized.texture
        sprite.size = sized.size
    }

    private func addSprite(_ name: String, depth: CGFloat) -> SKSpriteNode {
        let sprite = SKSpriteNode()
        sprite.name = name
        sprite.zPosition = depth
        addChild(sprite)
        return sprite
    }

    /// The symbol dot sits in the gap of the ring, at least 5 pt in radius so its symbol reads.
    private func symbolSprite(_ drawing: NodeDrawing, _ store: TextureStore) -> (sized: Sized, seat: CGPoint)? {
        guard let symbol = drawing.symbol, let style = drawing.dot else { return nil }
        let geometry = SessionGeometry(ringRadius: drawing.radius)
        let radius = max(geometry.dotRadius * style.scale, AccessibilityMetrics.symbolDotRadius)
        guard let sized = store.symbolDot(SymbolDot(radius: radius, tone: Self.tone(style), symbol: symbol)) else { return nil }
        return (sized, polar(geometry.ringRadius, SessionGeometry.gapCenter))
    }
}

/// A state dot with its symbol, drawn dark on the dot's tone.
struct SymbolDot: Hashable {
    let radius: Double
    let tone: Tone
    let symbol: StateSymbol
}

extension TextureStore {
    /// The focus ring: 2 pt in accent.
    func focusRing(radius: Double) -> Sized? {
        let pixels = pixels
        let key = ["focus", Int((radius * 4).rounded()), pixels] as [AnyHashable]
        return cached(key) { sized(AccessRaster.focusRing(radius: radius, scale: pixels), scale: pixels) }
    }

    func symbolDot(_ dot: SymbolDot) -> Sized? {
        let pixels = pixels
        let key = ["symbolDot", Int((dot.radius * 4).rounded()), dot.tone, dot.symbol, pixels] as [AnyHashable]
        return cached(key) { sized(AccessRaster.symbolDot(dot, scale: pixels), scale: pixels) }
    }
}

/// The bitmaps of the focus ring and the symbol dots.
enum AccessRaster {
    static func focusRing(radius: Double, scale: CGFloat) -> CGImage? {
        let width = Double(Metrics.focusWidth)
        return Canvas.square(radius: radius + width, margin: 1, scale: scale).image { context in
            context.strokeCircle(radius, width, Tokens.accent)
        }
    }

    static func symbolDot(_ dot: SymbolDot, scale: CGFloat) -> CGImage? {
        Canvas.square(radius: dot.radius, margin: 1, scale: scale).image { context in
            context.fillCircle(.zero, dot.radius, dot.tone)
            guard let glyph = glyph(dot) else { return }
            var rect = CGRect(x: -glyph.size.width / 2, y: -glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height)
            guard let image = glyph.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }
            context.draw(image, in: rect)
        }
    }

    /// The symbol in sky.base, sized to its share of the dot.
    static func glyph(_ dot: SymbolDot) -> NSImage? {
        let size = CGFloat(2 * dot.radius * AccessibilityMetrics.symbolScale)
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [Tokens.Sky.base.nsColor]))
        return NSImage(systemSymbolName: dot.symbol.rawValue, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }
}
