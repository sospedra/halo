import HaloKit
import SwiftUI

/// Step 4: size, ring, state dot, color and captions, on a session the graph's own sprites draw.
/// Names, Details and Motion are choices of the step, and the session follows each one at once.
struct SessionLesson: View {
    let guide: OnboardingGuide

    var body: some View {
        let look = SessionChoices(guide)
        VStack(alignment: .leading, spacing: Metrics.Onboarding.blockGap) {
            StepHeader(title: "Read a session at a glance",
                       line: Text("Each session is one Halo. You never need to open it to know how it is doing."))
            HStack(alignment: .center, spacing: Metrics.Onboarding.padding) {
                SessionSpecimen(look: look)
                    .frame(width: Metrics.Onboarding.lessonCanvas.width)
                VStack(alignment: .leading, spacing: Metrics.Onboarding.rowGap) {
                    Legend(symbol: "smallcircle.filled.circle", title: "Size is tokens", line: "A bigger Halo has used more.")
                    Legend(symbol: "arrow.clockwise.circle", title: "The ring is context", line: "It fills as the context window fills.")
                    Legend(dot: StateDot(tone: nil), title: "The dot is state", line: "It sits at the top right of the ring.")
                    StateKey()
                    Legend(symbol: "circle.grid.2x1.fill", title: "Color is family",
                           line: "Subagents and processes wear a quieter tone of their session.")
                    Legend(symbol: "waveform", title: "Under the name", line: look.captionLine)
                }
            }
            .frame(maxHeight: .infinity)
            ChoiceStrip(choices: LessonChoices.of(step: OnboardingFlow.readSession), guide: guide)
        }
        .padding(.bottom, Metrics.Onboarding.blockGap)
    }
}

/// The choices of step 4 as the session of the lesson draws them.
struct SessionChoices: Equatable {
    let curvedNames: Bool
    let detailsAlways: Bool
    let lively: Bool

    @MainActor init(_ guide: OnboardingGuide) {
        curvedNames = guide.picked(LessonChoices.names) == "curved"
        detailsAlways = guide.picked(LessonChoices.details) == "always"
        lively = guide.picked(LessonChoices.motion) == "lively"
    }

    /// The legend of the captions says when the second line shows.
    var captionLine: String {
        detailsAlways ? "State and wait time. Then tasks, lines changed and cost." : "State and wait time. Point at a session for tasks, lines changed and cost."
    }

    /// What VoiceOver reads for the picture.
    var spoken: String {
        [
            curvedNames ? "The name curves under the ring" : "The name is straight",
            detailsAlways ? "Tasks, lines changed and cost always show" : "Tasks, lines changed and cost show on hover",
            lively ? "It drifts" : "It stays still",
        ].joined(separator: ". ")
    }
}

/// The session of step 4. Its details show under the pointer when Details is On hover.
/// With Motion on Lively it drifts, unless the Mac reduces motion.
struct SessionSpecimen: View {
    let look: SessionChoices
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !drifts)) { context in
            SpecimenImage(image: Specimens.session(picture)).offset(drifts ? Self.drift(at: context.date) : .zero)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("A session named web-perf, thinking for 4 minutes")
        .accessibilityValue(look.spoken)
    }

    private var drifts: Bool { look.lively && !reduceMotion }

    private var picture: Specimens.SessionLook {
        Specimens.SessionLook(curvedNames: look.curvedNames, showsDetails: look.detailsAlways || hovered)
    }

    /// A slow circle around the session's place.
    static func drift(at date: Date) -> CGSize {
        let turn = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Motion.Onboarding.driftTurn) / Motion.Onboarding.driftTurn
        let angle = 2 * Double.pi * turn
        return CGSize(width: Metrics.Onboarding.drift * cos(angle), height: Metrics.Onboarding.drift * sin(angle))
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
                Text(title).haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
                Text(line).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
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
            .foregroundStyle(Tokens.Text.secondary.ink)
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
                    Text(name).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.primary.ink)
                }
            }
        }
        .padding(.leading, Metrics.Onboarding.legendIcon + Metrics.Onboarding.rowGap)
        .accessibilityElement(children: .combine)
    }
}

/// Step 5: the five other shapes and the four line drawings. Processes, files and old sessions are choices
/// of the step: a shape the graph hides says so on its card.
struct SkyLesson: View {
    let guide: OnboardingGuide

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
        let shown = SkyChoices(guide)
        VStack(alignment: .leading, spacing: Metrics.Onboarding.blockGap) {
            StepHeader(title: "Everything a session touches",
                       line: Text("Shape says what a thing is. Lines say how things relate, and they grow thicker with traffic."))
            HStack(spacing: Metrics.Onboarding.shapeGap) {
                ForEach(Self.shapes, id: \.1) { shape, title, line in
                    ShapeCard(shape: shape, title: title, line: line, hidden: shown.hides(shape))
                }
            }
            HStack(alignment: .top, spacing: Metrics.Onboarding.blockGap) {
                ForEach(Self.lines, id: \.1) { kind, title, line in
                    VStack(alignment: .leading, spacing: Metrics.Onboarding.lineGap) {
                        SpecimenImage(image: Specimens.line(kind)).padding(.bottom, Metrics.Onboarding.titleGap)
                        Text(title).haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
                        Text(line).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 0)
            ChoiceStrip(choices: LessonChoices.of(step: OnboardingFlow.readSky), guide: guide) { choice in
                if choice == LessonChoices.oldSessions { OldSessionSpecimen(shown: shown.oldSessions) }
            }
        }
        .padding(.bottom, Metrics.Onboarding.blockGap)
    }
}

/// The choices of step 5 as the shapes of the lesson follow them.
struct SkyChoices: Equatable {
    let processes: String?
    let artifacts: String?
    let oldSessions: Bool

    @MainActor init(_ guide: OnboardingGuide) {
        processes = guide.picked(LessonChoices.processes)
        artifacts = guide.picked(LessonChoices.artifacts)
        oldSessions = guide.picked(LessonChoices.oldSessions) != "never"
    }

    /// The graph leaves this shape out. A process shows with All. A dev server shows unless the choice is None.
    func hides(_ shape: Specimens.Shape) -> Bool {
        switch shape {
        case .process: processes != "all"
        case .server: processes == "none"
        case .file: artifacts == "none"
        case .subagent, .connection: false
        }
    }
}

/// An old session beside its choice: the dormant outline, faint when the graph hides old sessions.
struct OldSessionSpecimen: View {
    let shown: Bool

    var body: some View {
        SpecimenImage(image: Specimens.oldSession())
            .opacity(shown ? 1 : Metrics.Onboarding.hiddenOpacity)
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel("An old session")
            .accessibilityValue(shown ? "An outline on the graph" : ShapeCard.hiddenLine)
    }
}

struct ShapeCard: View {
    static let hiddenLine = "Hidden on the graph"

    let shape: Specimens.Shape
    let title: String
    let line: String
    var hidden = false

    var body: some View {
        VStack(spacing: Metrics.Onboarding.lineGap) {
            SpecimenImage(image: Specimens.shape(shape))
                .opacity(hidden ? Metrics.Onboarding.hiddenOpacity : 1)
                .frame(height: Metrics.Onboarding.shapeCanvas.height)
                .padding(.bottom, Metrics.Onboarding.titleGap)
            Text(title).haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
            Text(hidden ? Self.hiddenLine : line).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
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

/// Step 6: a sample permission card and six keys, who notifies, then the rule for risky commands.
/// The keys come from the KeyMap, so a remapped key shows here as in its menu item.
struct KeysLesson: View {
    let guide: OnboardingGuide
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
        VStack(alignment: .leading, spacing: Metrics.Onboarding.rowGap) {
            StepHeader(title: "Answer without leaving the keyboard",
                       line: Text("A permission prompt shows on the node, in the menu bar and as a notification. The first answer wins."))
            HStack(alignment: .center, spacing: Metrics.Onboarding.padding) {
                SampleCard(keyMap: keyMap)
                VStack(spacing: 0) {
                    ForEach(Array(Self.keys.enumerated()), id: \.offset) { index, key in
                        if index > 0 { Rectangle().fill(Tokens.Onboarding.separator.color).frame(height: Metrics.hairlineWidth) }
                        HStack {
                            Text(key.0).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.primary.ink)
                            Spacer(minLength: Metrics.Onboarding.rowGap)
                            KeyCaps(caps: [keyMap.chord(key.1).caps])
                        }
                        .frame(height: Metrics.Onboarding.keyRow)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isStaticText)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            GroupList {
                GroupRow(symbol: "infinity", tint: Tokens.Onboarding.owner, title: "Who notifies",
                         line: "Claude Code also sends notifications. Pick one, so nothing arrives twice.") {
                    Segments(choice: LessonChoices.owner, guide: guide)
                }
            }
            Text("A risky command such as \(SampleRequest.mono("rm -rf")) or \(SampleRequest.mono("git push --force")) never takes \(keyMap.label(.allow)). It needs a click or \(keyMap.label(.allowAlways)).")
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.secondary.ink)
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
        Text(text).font(TextStyle.mono(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.primary.ink)
    }
}
