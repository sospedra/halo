import HaloKit
import SwiftUI

/// The onboarding: one glass sheet, 760 pt wide, over the live sky (§ Screens › Onboarding).
/// The footer holds the seven step marks, the status line of the work behind the sheet, and the buttons.
/// The sheet is one dialog for VoiceOver.
public struct OnboardingSheet: View {
    /// How the sheet draws. ImageRenderer draws no glass and no AppKit view, such as a scroll view,
    /// so a picture of the sheet takes a flat surface and shows the exact change without scrolling.
    public enum Drawing: Sendable { case live, picture }

    let guide: OnboardingGuide
    let drawing: Drawing

    public init(guide: OnboardingGuide, drawing: Drawing = .live) {
        self.guide = guide
        self.drawing = drawing
    }

    public var body: some View {
        if let step = guide.step {
            VStack(spacing: 0) {
                StepBody(step: step, guide: guide)
                    .padding([.horizontal, .top], Metrics.Onboarding.padding)
                    .frame(width: Metrics.Onboarding.width, height: height(step), alignment: .top)
                Rectangle().fill(Tokens.Onboarding.separator.color).frame(height: Metrics.hairlineWidth)
                    .padding(.horizontal, Metrics.Onboarding.padding)
                OnboardingFooter(step: step, guide: guide)
                    .frame(height: Metrics.Onboarding.footerHeight)
            }
            .frame(width: Metrics.Onboarding.width)
            .modifier(SheetSurface(drawing: drawing))
            .environment(\.onboardingPicture, drawing == .picture)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityLabel("Welcome to Halo")
        }
    }

    /// Steps 1 to 6 share one height. Step 7 takes the height of its content.
    private func height(_ step: Int) -> CGFloat? {
        step == OnboardingFlow.last ? nil : Metrics.Onboarding.bodyHeight
    }
}

struct SheetSurface: ViewModifier {
    let drawing: OnboardingSheet.Drawing
    var shape = RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)

    func body(content: Content) -> some View {
        switch drawing {
        case .live:
            content.haloGlass(shape)
        case .picture:
            content
                .background(shape.fill(Tokens.Glass.opaque.color))
                .overlay(shape.strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth))
        }
    }
}

extension EnvironmentValues {
    /// True while the sheet draws as a picture. See `OnboardingSheet.Drawing`.
    @Entry var onboardingPicture = false
}

/// The content of one step.
struct StepBody: View {
    let step: Int
    let guide: OnboardingGuide

    var body: some View {
        switch step {
        case OnboardingFlow.first: WelcomeStep()
        case OnboardingFlow.connect: ConnectStep(guide: guide)
        case OnboardingFlow.permissions: PermissionsStep(guide: guide)
        case OnboardingFlow.readSession: SessionLesson(guide: guide)
        case OnboardingFlow.readSky: SkyLesson(guide: guide)
        case OnboardingFlow.keys: KeysLesson(guide: guide, keyMap: KeyMap(settings: guide.model.world.settings))
        default: ReadyStep(guide: guide)
        }
    }
}

/// The step marks, the status line, and Back and Continue.
struct OnboardingFooter: View {
    let step: Int
    let guide: OnboardingGuide

    var body: some View {
        let buttons = OnboardingFlow.buttons(step)
        HStack(spacing: Metrics.Onboarding.rowGap) {
            StepMarks(step: step)
            WorkStatus(line: guide.work)
            Spacer(minLength: Metrics.Onboarding.rowGap)
            HStack(spacing: Metrics.Onboarding.buttonGap) {
                if let secondary = buttons.secondary {
                    SheetButton(title: secondary) { guide.secondary() }
                }
                SheetButton(title: buttons.primary, primary: true) { guide.primary() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, Metrics.Onboarding.padding)
    }
}

/// Seven marks: a wide one for the current step, dots for the others.
struct StepMarks: View {
    let step: Int

    var body: some View {
        HStack(spacing: Metrics.Onboarding.markGap) {
            ForEach(OnboardingFlow.steps, id: \.self) { mark in
                Capsule()
                    .fill((mark == step ? Tokens.Text.primary : Tokens.Text.tertiary).color)
                    .frame(width: mark == step ? Metrics.Onboarding.markCurrent : Metrics.Onboarding.markDot,
                           height: Metrics.Onboarding.markDot)
            }
        }
        .accessibilityElement()
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Step \(step) of \(OnboardingFlow.last)")
    }
}

/// The status line of the work behind the sheet, with its progress ring. It is a polite live region:
/// VoiceOver hears it when the work moves to another phase, not at each count.
struct WorkStatus: View {
    let line: WorkLine

    var body: some View {
        HStack(spacing: Metrics.Onboarding.buttonGap) {
            ProgressRing(done: line.done)
            Text(line.text)
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.secondary.ink)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        .onChange(of: Self.phase(line)) { _, phase in Self.announce(phase) }
    }

    /// The line without its counts: "Hooks installed · 46 sessions read" is the phase "Hooks installed".
    static func phase(_ line: WorkLine) -> String {
        line.done ? line.text : String(line.text.prefix { !$0.isNumber }).trimmingCharacters(in: .whitespaces)
    }

    static func announce(_ text: String) {
        var announcement = AttributedString(text)
        announcement.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(announcement).post()
    }
}

/// A turning arc in the working spectrum while the work goes on. A check once it is done.
struct ProgressRing: View {
    let done: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: Metrics.Onboarding.ring))
                    .foregroundStyle(Tokens.Onboarding.done.color)
            } else {
                TimelineView(.animation(paused: reduceMotion)) { context in arc(turn(context.date)) }
            }
        }
        .frame(width: Metrics.Onboarding.ring, height: Metrics.Onboarding.ring)
        .accessibilityHidden(true)
    }

    private func turn(_ date: Date) -> Double {
        reduceMotion ? 0 : date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Motion.Onboarding.ringTurn) / Motion.Onboarding.ringTurn
    }

    private func arc(_ turn: Double) -> some View {
        ZStack {
            Circle().stroke(Tokens.Onboarding.ringTrack.color, lineWidth: Metrics.Onboarding.ringWidth)
            Circle()
                .trim(from: 0, to: Metrics.Onboarding.ringArc)
                .stroke(AngularGradient(colors: Tokens.State.working.map(\.color), center: .center),
                        style: StrokeStyle(lineWidth: Metrics.Onboarding.ringWidth, lineCap: .round))
                .rotationEffect(.radians(2 * .pi * turn))
        }
    }
}
