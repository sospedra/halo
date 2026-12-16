import Foundation
import HaloKit

/// The drawing of a session or teammate: ring, gap, state dot, disc, bars, glow, name and captions.
enum SessionDrawing {
    static func make(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> NodeDrawing {
        let geometry = SessionGeometry(tokens: tokens(of: node))
        var drawing = NodeDrawing(shape: shape(of: look), radius: geometry.ringRadius)
        drawing.tones = context.tones(of: node)
        drawing.teammate = node.kind == .teammate
        drawing.context = node.facts.context
        drawing.bars = context.activity[node.id] ?? []
        drawing.wait = wait(node, look, context.now)
        applyState(&drawing, node, look, context.options)
        drawing.name = Captions.name(node, look, geometry, context.options)
        drawing.nameRadius = context.options.curvedNames ? geometry.nameRadius : nil
        drawing.captions = Captions.session(node, look, context)
        return drawing
    }

    /// Input plus output over the session's life.
    static func tokens(of node: Node) -> Int {
        guard let tokens = node.facts.tokens else { return 0 }
        return tokens.input + tokens.output
    }

    static func shape(of look: NodeLook) -> NodeDrawing.Shape {
        switch look {
        case .sleeping: .sleeping
        case .dormant: .dormant
        default: .session
        }
    }

    /// The dot, the glow and the opacity of each state. The error flag wins over the state.
    static func applyState(_ drawing: inout NodeDrawing, _ node: Node, _ look: NodeLook, _ options: GraphOptions) {
        let style = dotStyle(node, look)
        drawing.dot = style
        drawing.glow = style?.glowOpacity ?? 0
        drawing.bodyOpacity = look == .idle ? ShapeMetrics.idleOpacity : 1
        drawing.animates = !options.reduceMotion && (style == .working || style == .needsYou)
    }

    static func dotStyle(_ node: Node, _ look: NodeLook) -> DotStyle? {
        guard look != .dormant, look != .gone else { return nil }
        if node.flags.contains(.error) { return .error }
        switch look {
        case .thinking, .tool: return .working
        case .needsYou: return .needsYou
        default: return .idle
        }
    }

    /// The share of the wait left before the next run: 1 when it just slept, 0 when it runs.
    static func wait(_ node: Node, _ look: NodeLook, _ now: Date) -> Double? {
        guard look == .sleeping, let wake = node.facts.wake else { return nil }
        let total = wake.every ?? wake.at.timeIntervalSince(node.since)
        guard total > 0 else { return 0 }
        return min(max(wake.at.timeIntervalSince(now) / total, 0), 1)
    }
}
