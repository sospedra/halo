import Foundation
import HaloKit

/// The symbol a state dot carries, so state never rests on color alone (A1).
public enum StateSymbol: String, Sendable, Hashable {
    case hand = "hand.raised.fill"
    case exclamation = "exclamationmark"
    case clock = "clock.fill"

    /// Needs you raises a hand, an error shows an exclamation mark, a sleeping session a clock.
    static func of(_ drawing: NodeDrawing) -> StateSymbol? {
        guard let dot = drawing.dot else { return nil }
        if drawing.shape == .sleeping { return .clock }
        switch dot {
        case .needsYou: return .hand
        case .error: return .exclamation
        case .working, .idle: return nil
        }
    }
}

/// What the accessibility settings change in a drawing: the focus ring, the state symbols and the text tones.
enum AccessDrawing {
    static func decorate(_ drawing: inout NodeDrawing, focused: Bool, options: GraphOptions) {
        drawing.focusRing = focused && !drawing.isGone ? drawing.radius + Double(Metrics.focusGap) : nil
        drawing.symbol = options.showsSymbols ? StateSymbol.of(drawing) : nil
        drawing.name = drawing.name.map { legible($0, options) }
        drawing.captions = drawing.captions.map { legible($0, options) }
    }

    /// Increase Contrast draws every line at 1.5 times its width.
    static func decorate(_ line: inout LineDrawing, options: GraphOptions) {
        guard options.increaseContrast else { return }
        line.width *= AccessibilityMetrics.contrastLineWidth
    }

    /// A project label, at the text size and in the tones of the contrast settings.
    static func label(_ line: CaptionLine, _ options: GraphOptions) -> CaptionLine {
        var next = legible(line, options)
        next.style = line.style.scaled(options.textSize)
        return next
    }

    /// Increase Contrast sets text to white.
    static func legible(_ line: CaptionLine, _ options: GraphOptions) -> CaptionLine {
        guard options.increaseContrast else { return line }
        var next = line
        next.runs = line.runs.map { TextRun($0.text, Tone.white(1)) }
        return next
    }

    /// The tone text draws in: its own, mixed toward white just enough to keep 4.5:1 against the brightest sky.
    /// A caption keeps its meaning, such as red for a failed process, and stays readable on every color field.
    static func drawn(_ tone: Tone) -> Tone {
        known[tone] ?? Contrast.legible(tone)
    }

    /// The drawn tone of each text tone the graph uses, worked out once.
    static let known: [Tone: Tone] = {
        let tones = [Tokens.Text.primary, Tokens.Text.secondary, Tokens.Text.tertiary, Tokens.State.needsYou, Tokens.State.error]
        return Dictionary(tones.map { ($0, Contrast.legible($0)) }) { first, _ in first }
    }()
}
