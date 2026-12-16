import HaloKit
import SwiftUI

/// Step 4: size, ring, state dot, color and captions, on a session the graph's own sprites draw.
struct SessionLesson: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Onboarding.blockGap) {
            StepHeader(title: "Read a session at a glance",
                       line: Text("Each session is one Halo. You never need to open it to know how it is doing."))
            HStack(alignment: .center, spacing: Metrics.Onboarding.padding) {
                SpecimenImage(image: Specimens.session())
                    .frame(width: Metrics.Onboarding.lessonCanvas.width)
                    .accessibilityLabel("A session named web-perf, thinking for 4 minutes")
                VStack(alignment: .leading, spacing: Metrics.Onboarding.rowGap) {
                    Legend(symbol: "smallcircle.filled.circle", title: "Size is tokens", line: "A bigger Halo has used more.")
                    Legend(symbol: "arrow.clockwise.circle", title: "The ring is context", line: "It fills as the context window fills.")
                    Legend(dot: StateDot(tone: nil), title: "The dot is state", line: "It sits at the top right of the ring.")
                    StateKey()
                    Legend(symbol: "circle.grid.2x1.fill", title: "Color is family",
                           line: "Subagents and processes wear a quieter tone of their session.")
                    Legend(symbol: "waveform", title: "Under the name", line: "State and wait time. Then tasks, lines changed and cost.")
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// One line of a lesson: a symbol or a dot, a title and its line.
struct Legend<Mark: View>: View {
    let mark: Mark
    let title: String
    let line: String

    init(dot: Mark, title: String, line: String) {
        mark = dot
        self.title = title
        self.line = line
    }

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.Onboarding.rowGap) {
            mark.frame(width: Metrics.Onboarding.legendIcon, height: Metrics.Onboarding.legendIcon)
            VStack(alignment: .leading, spacing: Metrics.Onboarding.lineGap) {
                Text(title).font(TextStyle.ui(TypeScale.body, .semibold).font).foregroundStyle(Tokens.Text.primary.color)
                Text(line).font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.secondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension Legend where Mark == LegendSymbol {
    init(symbol: String, title: String, line: String) {
        self.init(dot: LegendSymbol(name: symbol), title: title, line: line)
    }
}

struct LegendSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: Metrics.Onboarding.legendSymbol))
            .foregroundStyle(Tokens.Text.secondary.color)
    }
}

/// A state dot as the key shows it. No tone is the working spectrum.
struct StateDot: View {
    let tone: Tone?

    var body: some View {
        Circle()
            .fill(fill)
            .frame(width: Metrics.Onboarding.legendDot, height: Metrics.Onboarding.legendDot)
    }

    private var fill: AnyShapeStyle {
        guard let tone else { return AnyShapeStyle(AngularGradient(colors: Tokens.State.working.map(\.color), center: .center)) }
        return AnyShapeStyle(tone.color)
    }
}

/// The four dots with their names. State never rests on color alone.
struct StateKey: View {
    static let states: [(String, Tone?)] = [
        ("Working", nil), ("Needs you", Tokens.State.needsYou), ("Idle", Tokens.State.idle), ("Error", Tokens.State.error),
    ]

    var body: some View {
        HStack(spacing: Metrics.Onboarding.rowGap) {
            ForEach(Self.states, id: \.0) { name, tone in
                HStack(spacing: Metrics.Onboarding.dotGap) {
                    StateDot(tone: tone)
                    Text(name).font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.primary.color)
                }
            }
        }
        .padding(.leading, Metrics.Onboarding.legendIcon + Metrics.Onboarding.rowGap)
        .accessibilityElement(children: .combine)
    }
}

/// Step 5: the five other shapes and the four line drawings.
struct SkyLesson: View {
    static let shapes: [(Specimens.Shape, String, String)] = [
        (.subagent, "Subagent", "A helper the session started"),
        (.process, "Process", "A command it runs"),
        (.server, "Dev server", "A process that listens on a port"),
        (.connection, "Connection", "An MCP server and its call count"),
        (.file, "File", "A document it wrote. Space previews it"),
    ]

    static let lines: [(Specimens.Line, String, String)] = [
        (.owns, "Owns", "A solid line to what it started"),
        (.uses, "Uses", "A dotted line to what it calls or reads"),
        (.talks, "Talks", "The line swells as a message travels"),
        (.failed, "Not delivered", "Red and dashed, with a mark"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Onboarding.blockGap) {
            StepHeader(title: "Everything a session touches",
                       line: Text("Shape says what a thing is. Lines say how things relate, and they grow thicker with traffic."))
            HStack(spacing: Metrics.Onboarding.shapeGap) {
                ForEach(Self.shapes, id: \.1) { shape, title, line in ShapeCard(shape: shape, title: title, line: line) }
            }
            HStack(alignment: .top, spacing: Metrics.Onboarding.blockGap) {
                ForEach(Self.lines, id: \.1) { kind, title, line in
                    VStack(alignment: .leading, spacing: Metrics.Onboarding.lineGap) {
                        SpecimenImage(image: Specimens.line(kind)).padding(.bottom, Metrics.Onboarding.titleGap)
                        Text(title).font(TextStyle.ui(TypeScale.body, .semibold).font).foregroundStyle(Tokens.Text.primary.color)
                        Text(line).font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.secondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

struct ShapeCard: View {
    let shape: Specimens.Shape
    let title: String
    let line: String

    var body: some View {
        VStack(spacing: Metrics.Onboarding.lineGap) {
            SpecimenImage(image: Specimens.shape(shape))
                .frame(height: Metrics.Onboarding.shapeCanvas.height)
                .padding(.bottom, Metrics.Onboarding.titleGap)
            Text(title).font(TextStyle.ui(TypeScale.body, .semibold).font).foregroundStyle(Tokens.Text.primary.color)
            Text(line).font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.secondary.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Metrics.Onboarding.rowPadding)
        .frame(width: Metrics.Onboarding.shapeCard.width, height: Metrics.Onboarding.shapeCard.height)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(Tokens.Onboarding.group.color))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth))
        .accessibilityElement(children: .combine)
    }
}

/// Step 6: a sample permission card and six keys, then the rule for risky commands.
/// The keys come from the KeyMap, so a remapped key shows here as in its menu item.
struct KeysLesson: View {
    let keyMap: KeyMap

    static let keys: [(String, KeyCommand)] = [
        ("Jump to the next session that needs you", .needsYou),
        ("Allow", .allow),
        ("Deny", .deny),
        ("Quick Look at anything", .quickLook),
        ("Search sessions and files", .search),
        ("See every shortcut", .shortcuts),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Onboarding.blockGap) {
            StepHeader(title: "Answer without leaving the keyboard",
                       line: Text("A permission prompt shows on the node, in the menu bar and as a notification. The first answer wins."))
            HStack(alignment: .center, spacing: Metrics.Onboarding.padding) {
                NodeCard(row: SampleRequest.row, now: SampleRequest.now, actions: AskActions(send: { _ in }))
                VStack(spacing: 0) {
                    ForEach(Array(Self.keys.enumerated()), id: \.offset) { index, key in
                        if index > 0 { Rectangle().fill(Tokens.Onboarding.separator.color).frame(height: Metrics.hairlineWidth) }
                        HStack {
                            Text(key.0).font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.primary.color)
                            Spacer(minLength: Metrics.Onboarding.rowGap)
                            KeyCaps(caps: [keyMap.chord(key.1).caps])
                        }
                        .frame(height: Metrics.Onboarding.keyRow)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            Text("A risky command such as \(SampleRequest.mono("rm -rf")) or \(SampleRequest.mono("git push --force")) never takes \(keyMap.label(.allow)). It needs a click or \(keyMap.label(.allowAlways)).")
                .font(TextStyle.ui(TypeScale.body, .regular).font)
                .foregroundStyle(Tokens.Text.secondary.color)
        }
    }
}

/// The request on the sample card of step 6, as on the Keys board.
@MainActor enum SampleRequest {
    static let now = SampleSky.now
    static let row = AskRow(
        id: PermissionID("onboarding/sample"), node: SampleSky.auth, name: "auth-statechart", finish: .blush,
        call: ToolCall(id: ToolCallID("onboarding/sample"), tool: "Bash", verb: .run, summary: "pnpm test --filter auth"),
        folder: "~/code/lantern", rule: nil, since: now.addingTimeInterval(-120)
    )

    static func mono(_ text: String) -> Text {
        Text(text).font(TextStyle.mono(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.primary.color)
    }
}
