import HaloKit
import SwiftUI

/// The fonts, tones and symbols of the inspector, all from the design system.
enum InspectorStyle {
    static let caption = TextStyle.ui(TypeScale.caption, .regular)
    static let captionStrong = TextStyle.ui(TypeScale.caption, .semibold)
    static let body = TextStyle.ui(TypeScale.body, .regular)
    static let bodyStrong = TextStyle.ui(TypeScale.body, .semibold)
    static let title = TextStyle.ui(TypeScale.title, .semibold)
    static let headline = TextStyle.ui(TypeScale.headline, .semibold)
    static let mono = TextStyle.mono(TypeScale.caption, .regular)
    static let monoBody = TextStyle.mono(TypeScale.body, .regular)

    static let primary = Tokens.Text.primary.ink
    static let secondary = Tokens.Text.secondary.ink
    static let tertiary = Tokens.Text.tertiary.ink
    static let fill = Tokens.hairline.color
    static let accent = Tokens.accent.color
    static let error = Tokens.State.error.color
    static let needsYou = Tokens.State.needsYou.color

    /// The symbol of a thinking row of the transcript.
    static let thinkingSymbol = "brain"
    /// The symbol of a note of the transcript: a slash command, or a line the agent's program wrote for itself.
    static let noteSymbol = "terminal"

    /// The glyph of a kind, as the graph draws its shape.
    static func glyph(_ kind: NodeKind) -> String {
        switch kind {
        case .session: "smallcircle.filled.circle"
        case .teammate: "circle.circle"
        case .subagent: "circle.fill"
        case .process: "app.badge"
        case .connection: "hexagon"
        case .artifact: "doc.text"
        }
    }

    /// The symbol of a state. A1: state never rests on color alone.
    static func symbol(_ look: NodeLook) -> String {
        switch look {
        case .thinking, .tool, .calling, .running: "circle.dotted"
        case .needsYou: "hand.raised.fill"
        case .sleeping: "clock"
        case .dormant: "circle.dashed"
        case .exitedFailed, .failing, .missing: "exclamationmark.circle.fill"
        case .listening: "dot.radiowaves.right"
        default: "circle.fill"
        }
    }

    static func tone(_ look: NodeLook) -> Color {
        switch look {
        case .needsYou: needsYou
        case .exitedFailed, .failing, .missing: error
        case .thinking, .tool, .calling, .running, .listening: Tokens.State.working[2].color
        default: Tokens.State.idle.color
        }
    }

    /// The light tone of a node's finish: its own for a session, its owner's muted one for the things it owns.
    static func finish(_ node: NodeID, in world: World) -> Color {
        if let finish = world.colors[node] { return finish.tones.light.color }
        let owner = world.nodes[node]?.owner
        return owner.flatMap { world.colors[$0] }?.tones.mutedLight.color ?? Tokens.Text.secondary.color
    }
}

/// A key cap of the footer hints.
struct KeyCap: View {
    let key: String

    var body: some View {
        Text(key)
            .haloFont(InspectorStyle.mono)
            .foregroundStyle(InspectorStyle.secondary)
            .padding(.horizontal, InspectorMetrics.tightGap)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius / 2).fill(InspectorStyle.fill))
    }
}
