import Foundation
import HaloKit

/// One run of a caption, in one tone.
public struct TextRun: Sendable, Hashable {
    public var text: String
    public var tone: Tone

    public init(_ text: String, _ tone: Tone) {
        self.text = text
        self.tone = tone
    }
}

/// A trailing symbol of a caption: the check state of a pull request.
public enum CaptionSymbol: String, Sendable, Hashable {
    case check = "checkmark"
    case cross = "xmark"
    case clock = "clock"
}

/// One line of text under a node, or one line of a project label.
public struct CaptionLine: Sendable, Hashable {
    public var runs: [TextRun]
    public var style: TextStyle
    public var symbol: CaptionSymbol?
    public var tracking: CGFloat = 0

    public init(_ runs: [TextRun], _ style: TextStyle, symbol: CaptionSymbol? = nil) {
        self.runs = runs
        self.style = style
        self.symbol = symbol
    }

    public var text: String { runs.map(\.text).joined() }
}

/// What a node draws. A pure function of the node, its look and the context builds it.
public struct NodeDrawing: Sendable, Hashable {
    public enum Shape: Sendable, Hashable {
        case session, sleeping, dormant, subagent, process, listening, hexagon, paper
    }

    public var shape: Shape
    /// R for a session, r for a subagent, half the side of a squircle, the hexagon radius, half the paper height.
    public var radius: Double
    /// The node's tones. Owned things wear the muted pair of their session. Neutral shapes have none.
    public var tones: FinishTones?
    public var dot: DotStyle?
    /// The opacity of the glow. Zero draws none.
    public var glow = 0.0
    /// Ring, disc and bars draw at this opacity.
    public var bodyOpacity = 1.0
    /// The ring fill, 0...1.
    public var context: Double?
    public var teammate = false
    /// The share of the wait still left before a sleeping session runs, 1 to 0.
    public var wait: Double?
    public var bars: [Double] = []
    public var name: CaptionLine?
    /// The name curves under the ring on this radius. nil draws it straight.
    public var nameRadius: Double?
    public var captions: [CaptionLine] = []
    /// A red badge with an exclamation mark at the top right.
    public var badge = false
    /// The green dot of an open port at the top left.
    public var portOpen = false
    /// Text inside the shape: the port of a listening process, the call count of a connection.
    public var inside: String?
    public var edge: Tone?
    /// A light edge glow on a fresh artifact.
    public var fresh = false
    /// The node moves on its own: the spectrum turns, the glow breathes, process bars run.
    public var animates = false
    /// The focus ring's radius: 2 pt in accent at R + 6. nil when the node has no focus.
    public var focusRing: Double?
    /// The symbol on the state dot, with symbols on or Differentiate Without Color.
    public var symbol: StateSymbol?

    public init(shape: Shape, radius: Double) {
        self.shape = shape
        self.radius = radius
    }

    /// Half the side of the square the node's hit area covers.
    public var hitRadius: Double { max(radius, Double(Metrics.hitArea) / 2) }
    /// The node draws nothing: it is gone.
    public var isGone: Bool { bodyOpacity <= ShapeMetrics.goneOpacity }
}

extension NodeDrawing {
    /// The drawing of any node.
    public static func make(_ node: Node, _ look: NodeLook, in context: DrawingContext) -> NodeDrawing {
        var drawing: NodeDrawing
        switch node.kind {
        case .session, .teammate: drawing = SessionDrawing.make(node, look, context)
        case .subagent: drawing = ShapeDrawing.subagent(node, look, context)
        case .process: drawing = ShapeDrawing.process(node, look, context)
        case .connection: drawing = ShapeDrawing.connection(node, look, context)
        case .artifact: drawing = ShapeDrawing.artifact(node, look, context)
        }
        if look == .gone || context.hides(node, look) { drawing.bodyOpacity = ShapeMetrics.goneOpacity }
        drawing.glow = min(1, drawing.glow * context.options.glowGain)
        StillSlot.fit(&drawing, node, context)
        AccessDrawing.decorate(&drawing, .init(look: look, focused: context.focused == node.id), options: context.options)
        return drawing
    }
}
