import HaloKit
import SwiftUI

/// What a card's buttons do besides answering: open the inspector, and send other intents.
public struct AskActions {
    public var send: @MainActor (Intent) -> Void
    public var inspect: @MainActor (NodeID) -> Void

    public init(send: @escaping @MainActor (Intent) -> Void, inspect: @escaping @MainActor (NodeID) -> Void = { _ in }) {
        self.send = send
        self.inspect = inspect
    }

    /// Answers through a board, and opens the inspector through `inspect`.
    @MainActor public init(board: AskBoard, inspect: @escaping @MainActor (NodeID) -> Void = { _ in }) {
        self.init(send: { board.send($0) }, inspect: inspect)
    }

    @MainActor func decide(_ id: PermissionID, _ decision: Decision) {
        send(.decide(id, decision))
    }
}

/// The red Risky tag with the rule that matched.
public struct RiskyTag: View {
    let rule: String

    public init(rule: String) { self.rule = rule }

    public var body: some View {
        HStack(spacing: Metrics.Card.tagPadding.horizontal) {
            Text(AskText.risky).font(TextStyle.ui(TypeScale.caption, .semibold).font)
            Text(rule).font(TextStyle.ui(TypeScale.caption, .regular).font)
        }
        .foregroundStyle(Tokens.Card.risky.color)
        .padding(.horizontal, Metrics.Card.tagPadding.horizontal)
        .padding(.vertical, Metrics.Card.tagPadding.vertical)
        .background(Capsule().fill(Tokens.Card.riskyFill.color))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(AskText.risky): \(rule)")
    }
}

/// The finish dot and the agent's name, with the wait time in the needs-you tone.
struct AskHeader: View {
    let name: String
    let finish: Finish?
    let since: Date
    let now: Date

    var body: some View {
        HStack(spacing: Metrics.Card.spacing) {
            Circle().fill((finish?.tones.light ?? Tokens.State.idle).color)
                .frame(width: Metrics.Card.dot, height: Metrics.Card.dot)
            Text(name).font(TextStyle.ui(TypeScale.title, .semibold).font).foregroundStyle(Tokens.Text.primary.color)
                .lineLimit(1)
            Spacer(minLength: Metrics.Card.spacing)
            Text(AskText.waiting(since: since, now: now))
                .font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Card.needsYou.color)
                .accessibilityValue(AskText.exact(since))
        }
    }
}

/// A box of mono text, such as the command.
struct CodeBox: View {
    let text: String
    var lineLimit: Int?

    var body: some View {
        Text(text)
            .font(TextStyle.mono(TypeScale.body, .regular).font)
            .foregroundStyle(Tokens.Text.primary.color)
            .lineLimit(lineLimit)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Metrics.Card.codePadding)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(Tokens.Card.code.color))
    }
}

/// A passing hint of chart 2, in place of the key that did not act.
struct HintLine: View {
    let text: String
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        Label(keyMap.naming(text), systemImage: "hand.raised")
            .font(TextStyle.ui(TypeScale.caption, .regular).font)
            .foregroundStyle(Tokens.Card.needsYou.color)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A card button: a title, and the key that does the same when one does, as the person set it.
struct CardButton: View {
    let title: String
    var command: KeyCommand?
    var primary = false
    let action: @MainActor () -> Void
    @Environment(\.keyMap) private var keyMap

    private var keys: String? { command.map(keyMap.label) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.Card.tagPadding.horizontal) {
                Text(title).font(TextStyle.ui(TypeScale.body, .semibold).font)
                if let keys { Text(keys).font(TextStyle.ui(TypeScale.caption, .regular).font).opacity(Tokens.Card.keyOpacity) }
            }
            .foregroundStyle(Tokens.Text.primary.color)
            .frame(maxWidth: .infinity, minHeight: Metrics.hitArea)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(fill.color))
            .contentShape(RoundedRectangle(cornerRadius: Metrics.controlRadius))
        }
        .buttonStyle(.plain)
        .help(command.map { keyMap.tooltip($0, title: title) } ?? title)
    }

    private var fill: Tone { primary ? Tokens.Card.primary : Tokens.Card.control }
}

/// The glass of a card, with the needs-you outline.
struct CardSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(Metrics.Card.padding)
            .haloGlass(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(Tokens.Card.needsYou.color, lineWidth: Metrics.Card.outline)
            )
    }
}

extension View {
    func askCard() -> some View { modifier(CardSurface()) }
}

/// The time a card counts its wait from: the wall clock, at the card's tick.
struct CardClock<Content: View>: View {
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        TimelineView(.periodic(from: .now, by: Motion.Card.tick)) { context in content(context.date) }
    }
}
