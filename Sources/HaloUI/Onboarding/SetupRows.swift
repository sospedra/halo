import Foundation
import HaloKit

/// One switch of the Connect step: a setup step of a provider, its exact change and chart 13's look of it.
public struct SetupRow: Identifiable, Sendable, Equatable {
    /// The World.setup key, "<provider>/<step id>".
    public let id: String
    public let title: String
    public let blurb: String
    public let symbol: String
    public let tint: Tone
    /// The exact change, while a provider lists the step.
    public let change: String?
    public let look: SetupLook?
    /// The person's last choice, `setup.<key>`. Nil before the first.
    public let choice: Bool?
    public let reason: String?

    /// The switch: the person's last choice, which shows before chart 13 follows it. Before the first choice
    /// it is the proposal: on, or off for a step chart 13 holds declined. A step that failed is off.
    public var isOn: Bool {
        switch look {
        case .failed: false
        case .declined: choice ?? false
        case .applied, .applying, .missing, nil: choice ?? true
        }
    }

    /// No choice yet: Connect approves the step, and Not now declines it.
    public var awaitsChoice: Bool {
        choice == nil && (look == .missing || (look == nil && change != nil))
    }

    /// A step that no provider lists and chart 13 never started is in place by other means. Its switch rests.
    public var isEnabled: Bool {
        look != .applying && (look != nil || change != nil)
    }

    public var isWorking: Bool { look == .applying }

    /// Someone removed the change by hand: chart 13 took the applied step back to missing while its switch stays on.
    public var wasRemoved: Bool { look == .missing && choice == true }

    /// The setting that holds the switch.
    public var setting: String { "setup.\(id)" }
}

/// The rows of the Connect step: the Claude Code steps in the order of § Setup steps, then any other step
/// a provider lists. The copy follows the Connect board.
public enum SetupRows {
    struct Copy {
        let key: String
        let title: String
        let blurb: String
        let symbol: String
        let tint: Tone
    }

    static let claudeCode = [
        Copy(key: "claude-code/hooks", title: "Hooks",
             blurb: "Live state, permission prompts and chat. Claude Code tells Halo what each session does.",
             symbol: "link", tint: Tokens.Onboarding.hooks),
        Copy(key: "claude-code/statusLine", title: "Status line",
             blurb: "Context used, cost and plan limits. Your own status line keeps working.",
             symbol: "gauge.with.dots.needle.33percent", tint: Tokens.Onboarding.statusLine),
    ]

    /// The rows over the World and the steps the providers list now.
    public static func make(_ world: World, listed: [String: SetupStep]) -> [SetupRow] {
        let known = Set(claudeCode.map(\.key))
        let others = listed.filter { !known.contains($0.key) }.sorted { $0.key < $1.key }.map { key, step in
            Copy(key: key, title: step.title, blurb: "", symbol: "puzzlepiece.extension", tint: Tokens.Onboarding.menuBar)
        }
        return (claudeCode + others).map { row($0, world, listed[$0.key]) }
    }

    static func row(_ copy: Copy, _ world: World, _ step: SetupStep?) -> SetupRow {
        let choice: Bool? = if case .bool(let on)? = world.settings["setup.\(copy.key)"] { on } else { nil }
        return SetupRow(
            id: copy.key, title: copy.title, blurb: copy.blurb, symbol: copy.symbol, tint: copy.tint,
            change: step?.change, look: ChartLooks().look(ofSetup: world.setup[copy.key]),
            choice: choice, reason: world.setupReasons[copy.key]
        )
    }

    /// The steps someone removed by hand, in the order of § Setup steps, for the restore banner.
    public static func removed(_ world: World) -> [SetupRow] {
        let known = Set(claudeCode.map(\.key))
        let others = world.setup.keys.filter { !known.contains($0) }.sorted().map { key in
            Copy(key: key, title: title(of: key), blurb: "", symbol: "puzzlepiece.extension", tint: Tokens.Onboarding.menuBar)
        }
        return (claudeCode + others).map { row($0, world, nil) }.filter(\.wasRemoved)
    }

    /// The steps someone removed by hand, as the window shows them. A step the person switched on here
    /// waits for chart 13 to follow, so it is not one of them.
    @MainActor public static func removed(_ model: ShellModel) -> [SetupRow] {
        removed(model.tables).filter { !model.awaitsPatch($0.setting) }
    }

    /// A step no copy names reads by its id: "claude-code/notifications" is Notifications.
    static func title(of key: String) -> String {
        let id = key.split(separator: "/").last.map(String.init) ?? key
        return id.prefix(1).uppercased() + id.dropFirst()
    }

    /// The look of the hooks step of any provider: the status line of step 3 names it.
    static func hooks(_ world: World) -> SetupLook? {
        let key = world.setup.keys.sorted().first { $0.hasSuffix("/hooks") }
        return ChartLooks().look(ofSetup: key.flatMap { world.setup[$0] })
    }
}
