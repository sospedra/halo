import Foundation
import HaloKit

/// The other five shapes. Shape says what a thing is before color does.
enum ShapeDrawing {
    static func subagent(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> NodeDrawing {
        let session = SessionGeometry(tokens: SessionDrawing.tokens(of: node)).ringRadius / 2
        let range = ShapeMetrics.subagentRange
        var drawing = NodeDrawing(shape: .subagent, radius: min(max(session, range.lowerBound), range.upperBound))
        drawing.tones = context.tones(of: node)
        drawing.context = node.facts.context
        let working = look == .thinking || look == .tool
        drawing.glow = working ? DotStyle.working.glowOpacity : 0
        drawing.bodyOpacity = look == .idle ? ShapeMetrics.idleOpacity : 1
        if context.attends(node.id) || context.zoom >= Metrics.detailZoom {
            drawing.captions = [label(node.name, context)]
        }
        return drawing
    }

    static func process(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> NodeDrawing {
        let listening = look == .listening
        let side = listening ? ShapeMetrics.listeningSide : ShapeMetrics.processSide
        var drawing = NodeDrawing(shape: listening ? .listening : .process, radius: side / 2)
        drawing.tones = context.tones(of: node)
        drawing.inside = listening ? node.facts.ports.first.map(String.init) : nil
        drawing.portOpen = listening
        drawing.badge = look == .exitedFailed
        drawing.animates = look == .running && !context.options.reduceMotion
        drawing.captions = small(processLabel(node, look, context), node.id, context)
        return drawing
    }

    static func connection(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> NodeDrawing {
        var drawing = NodeDrawing(shape: .hexagon, radius: ShapeMetrics.hexagonRadius)
        drawing.inside = "\(node.facts.calls)"
        drawing.edge = look == .failing ? Tokens.State.error : Tokens.Node.connectionEdge
        drawing.captions = small(label(node.name, context), node.id, context)
        return drawing
    }

    static func artifact(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> NodeDrawing {
        var drawing = NodeDrawing(shape: .paper, radius: ShapeMetrics.paper.height / 2)
        drawing.fresh = look == .fresh
        drawing.bodyOpacity = look == .missing ? ShapeMetrics.missingOpacity : 1
        drawing.captions = small(label(node.name, context), node.id, context)
        return drawing
    }

    /// Small labels hide with caption line 1, unless the node has the pointer or the focus.
    static func small(_ line: CaptionLine, _ id: NodeID, _ context: DrawingContext) -> [CaptionLine] {
        context.attends(id) || context.zoom >= Metrics.captionZoom ? [line] : []
    }

    static func label(_ text: String, _ context: DrawingContext) -> CaptionLine {
        CaptionLine([TextRun(text, Tokens.Text.secondary)], mono(context))
    }

    /// The command name. A failed process adds its reason in red beside it.
    static func processLabel(_ node: Node, _ look: NodeLook, _ context: DrawingContext) -> CaptionLine {
        var runs = [TextRun(node.name, Tokens.Text.secondary)]
        if look == .exitedFailed {
            let reason = node.facts.exit.map { "exit \($0)" } ?? "failed"
            runs.append(TextRun(Captions.separator + reason, Tokens.State.error))
        }
        return CaptionLine(runs, mono(context))
    }

    static func mono(_ context: DrawingContext) -> TextStyle {
        TextStyle.mono(TypeScale.caption, .regular).scaled(context.options.textSize)
    }
}
