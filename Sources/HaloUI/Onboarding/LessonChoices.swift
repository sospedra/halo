import HaloKit
import SwiftUI

/// One choice a step of the onboarding offers: a setting of § Settings, under the same key, with the values
/// the step shows. A pick is stored at once.
public struct LessonChoice: Identifiable, Sendable, Equatable {
    public struct Option: Sendable, Equatable {
        public let value: String
        public let title: String

        init(_ value: String, _ title: String) {
            self.value = value
            self.title = title
        }
    }

    public let key: String
    public let title: String
    public let options: [Option]
    /// The value a store without the key reads as. Nil shows no option as picked until the person picks one.
    public let fallback: String?

    public var id: String { key }

    /// The value the settings hold, else the default.
    public func picked(in settings: [String: SettingValue]) -> String? {
        guard case .text(let value) = settings[key] else { return fallback }
        return value
    }

    func setting(_ value: String) -> Setting { Setting(key: key, value: .text(value)) }
}

/// The choices of the lesson steps, with the defaults of the settings table.
public enum LessonChoices {
    public static let detailsKey = "appearance.details"
    public static let motionKey = "appearance.motion"

    public static let names = LessonChoice(
        key: AppearanceSettings.names, title: "Names",
        options: [.init("straight", "Straight"), .init("curved", "Curved")], fallback: "straight"
    )
    public static let details = LessonChoice(
        key: detailsKey, title: "Details",
        options: [.init("hover", "On hover"), .init("always", "Always")], fallback: "hover"
    )
    public static let motion = LessonChoice(
        key: motionKey, title: "Motion",
        options: [.init("still", "Still"), .init("lively", "Lively")], fallback: "still"
    )
    public static let processes = LessonChoice(
        key: GraphSettings.processes, title: "Show processes",
        options: [.init("listening", "Only those that listen"), .init("all", "All"), .init("none", "None")], fallback: "listening"
    )
    public static let artifacts = LessonChoice(
        key: GraphSettings.artifacts, title: "Show files",
        options: [.init("documents", "Documents"), .init("all", "All"), .init("none", "None")], fallback: "documents"
    )
    public static let oldSessions = LessonChoice(
        key: GraphSettings.dormantFor, title: "Show old sessions",
        options: [.init("never", "Never"), .init("24h", "For 24 hours")], fallback: "never"
    )
    /// Chart 8. Before the first pick the owner is "ask", which is neither option.
    public static let owner = LessonChoice(
        key: Permissions.ownerKey, title: "Who notifies",
        options: [.init(Permissions.halo, "Halo"), .init(Permissions.agent, "Claude Code")], fallback: nil
    )

    /// The choices of a step, in the order the step shows them.
    public static func of(step: Int) -> [LessonChoice] {
        switch step {
        case OnboardingFlow.permissions: [owner]
        case OnboardingFlow.readSession: [names, details, motion]
        case OnboardingFlow.readSky: [processes, artifacts, oldSessions]
        case OnboardingFlow.keys: [owner]
        default: []
        }
    }
}

/// A choice as segments. A click on a segment stores its value.
struct Segments: View {
    let choice: LessonChoice
    let guide: OnboardingGuide

    var body: some View {
        let picked = guide.picked(choice)
        HStack(spacing: 0) {
            ForEach(choice.options, id: \.value) { option in segment(option, picked: picked == option.value) }
        }
        .padding(Metrics.Onboarding.lineGap)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Tokens.Onboarding.code.color))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(choice.title)
    }

    private func segment(_ option: LessonChoice.Option, picked: Bool) -> some View {
        Button { guide.pick(choice, option.value) } label: {
            Text(option.title)
                .haloFont(.ui(TypeScale.body, picked ? .semibold : .regular))
                .foregroundStyle((picked ? Tokens.Text.primary : Tokens.Text.secondary).ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Metrics.Onboarding.segmentPadding)
                .frame(minWidth: Metrics.hitArea, minHeight: Metrics.hitArea)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius - Metrics.Onboarding.lineGap, style: .continuous)
                    .fill((picked ? Tokens.Onboarding.selected : Tokens.Onboarding.unselected).color))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// The choices of a lesson step in one line under the lesson: each a title over its segments.
struct ChoiceStrip<Mark: View>: View {
    let choices: [LessonChoice]
    let guide: OnboardingGuide
    /// A specimen after the segments of a choice, such as the old session of step 5.
    @ViewBuilder var mark: (LessonChoice) -> Mark

    var body: some View {
        HStack(alignment: .bottom, spacing: Metrics.Onboarding.rowGap) {
            ForEach(choices) { choice in
                VStack(alignment: .leading, spacing: Metrics.Onboarding.dotGap) {
                    Text(choice.title).haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
                    HStack(spacing: Metrics.Onboarding.buttonGap) {
                        Segments(choice: choice, guide: guide)
                        mark(choice)
                    }
                }
                if choice != choices.last { Spacer(minLength: 0) }
            }
        }
    }
}

extension ChoiceStrip where Mark == EmptyView {
    init(choices: [LessonChoice], guide: OnboardingGuide) {
        self.init(choices: choices, guide: guide) { _ in EmptyView() }
    }
}
