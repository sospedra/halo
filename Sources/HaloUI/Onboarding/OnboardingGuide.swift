import Foundation
import HaloKit
import SwiftUI

/// The onboarding of § Screens › Onboarding over the shell's model.
///
/// 1. The step is chart 12's: the overlay region holds `onboarding(step)`. `onboarding.step` keeps it,
///    so the sheet resumes at the same step after the window closes or the app restarts.
/// 2. Each switch, choice and Allow button acts at once, not at the end.
/// 3. Connect approves the setup steps the person did not choose yet. Not now declines them,
///    which leaves the link hookless and the app read-only.
@MainActor @Observable public final class OnboardingGuide {
    @ObservationIgnored public let model: ShellModel
    @ObservationIgnored private let window: OnboardingWindow
    @ObservationIgnored private let system: OnboardingSystem
    /// The setup steps the providers list now.
    public private(set) var listed: [String: SetupStep] = [:]
    public private(set) var grants: [OnboardingAsk: OnboardingGrant] = [:]
    public private(set) var asking: Set<OnboardingAsk> = []
    /// The sessions that were live when the hooks went in. They stay read-only until they restart.
    public private(set) var beforeHooks: Set<NodeID> = []
    /// The person opened Halo before Core was live. The status line then shows in the toolbar until it is.
    public private(set) var leftEarly = false

    public init(model: ShellModel, window: OnboardingWindow, system: OnboardingSystem) {
        self.model = model
        self.window = window
        self.system = system
    }

    /// The open step, nil while the sheet is closed.
    public var step: Int? {
        guard case .onboarding(let step) = model.ui.overlay else { return nil }
        return step
    }

    // MARK: - Opening and moving

    /// At launch: from the stored step, or from step 1 at the first launch. Nothing once step 7 ended.
    public func openAtLaunch() {
        guard let step = OnboardingFlow.entry(model.world.settings) else { return }
        open(at: step)
    }

    /// Help › Welcome to Halo.
    public func openFromHelp() {
        open(at: OnboardingFlow.resume(model.world.settings))
    }

    public func open(at step: Int) {
        go(to: step)
        Task { await refreshSteps() }
    }

    /// The main button of the footer: Get started, Connect, Continue or Open Halo.
    public func primary() {
        guard let step else { return }
        switch step {
        case OnboardingFlow.connect: connect()
        case OnboardingFlow.last: finish()
        default: go(to: step + 1)
        }
    }

    /// The other button: Not now on step 2, else Back.
    public func secondary() {
        guard let step, step > OnboardingFlow.first else { return }
        if step == OnboardingFlow.connect { return notNow() }
        go(to: step - 1)
    }

    func go(to step: Int) {
        let next = min(max(step, OnboardingFlow.first), OnboardingFlow.last)
        window.handle(.onboarding(next))
        store(next)
        if next == OnboardingFlow.permissions { Task { await readAnswers() } }
    }

    /// Step 7 ends. The onboarding opens again only from Help.
    public func finish() {
        leftEarly = !sky.isLive
        store(OnboardingFlow.ended)
        window.handle(.onboarding(nil))
    }

    /// Show them, on step 7: the sheet ends and the app shows the read-only sessions.
    public func showReadOnly() {
        let sessions = sky.readOnly
        finish()
        system.showReadOnly(sessions)
    }

    private func store(_ step: Int) {
        let value = SettingValue.number(Double(step))
        guard model.world.settings[OnboardingFlow.stepKey] != value else { return }
        window.send(.set(Setting(key: OnboardingFlow.stepKey, value: value)))
    }

    // MARK: - Setup steps

    public var rows: [SetupRow] { SetupRows.make(model.world, listed: listed) }

    public func connect() {
        for row in rows where row.awaitsChoice { set(row, on: true) }
        go(to: OnboardingFlow.permissions)
    }

    public func notNow() {
        for row in rows where row.awaitsChoice { set(row, on: false) }
        go(to: OnboardingFlow.permissions)
    }

    /// A switch of step 2, and Retry after a failure. Chart 13 applies or reverts the step.
    public func set(_ row: SetupRow, on: Bool) {
        window.send(.set(Setting(key: row.setting, value: .bool(on))))
    }

    public func refreshSteps() async {
        listed = await system.steps()
    }

    // MARK: - Permissions

    /// A switch or a choice of step 3, as a setting.
    public func set(_ key: String, _ value: SettingValue) {
        window.send(.set(Setting(key: key, value: value)))
    }

    /// The option of a choice that shows as picked.
    public func picked(_ choice: LessonChoice) -> String? {
        choice.picked(in: model.world.settings)
    }

    /// A click on an option of a choice, stored at once under the key Settings uses.
    public func pick(_ choice: LessonChoice, _ value: String) {
        window.send(.set(choice.setting(value)))
    }

    /// An Allow button: macOS asks the person, and the row shows the answer.
    public func ask(_ ask: OnboardingAsk) async {
        guard asking.insert(ask).inserted else { return }
        grants[ask] = await system.ask(ask)
        asking.remove(ask)
    }

    /// Open System Settings, on a row macOS denied.
    public func openSettings(_ ask: OnboardingAsk) {
        system.openSettings(ask)
    }

    /// Step 3 opened, or the person came back to Halo, maybe from System Settings. Each row takes the answer
    /// macOS holds now, with no prompt. A row with no answer yet keeps its Allow button.
    public func readAnswers() async {
        for ask in OnboardingAsk.allCases {
            guard let held = await system.read(ask) else { continue }
            grants[ask] = held
        }
    }

    // MARK: - The halo command

    /// Step 7's offer to link the halo command into ~/.local/bin. Settings › Advanced shows the same one.
    public var commandLink: CommandLinkOffer? { system.commandLink }

    // MARK: - The World

    public var sky: SkyCount { SkyCount(model.world, looks: model.looks, beforeHooks: beforeHooks) }

    /// The status line under the sheet, for the open step, or for step 7 once the sheet closed.
    public var work: WorkLine {
        OnboardingWork.line(step ?? OnboardingFlow.last, sky, hooks: SetupRows.hooks(model.world))
    }

    /// Takes a patch after the shell's model applied it. When the hooks go in, every live session is noted:
    /// it started before them. A setup step or a link that changed asks the providers for their steps again.
    public func observe(_ patch: WorldPatch) {
        let looks = ChartLooks()
        let hooks = patch.setup.filter { $0.key.hasSuffix("/hooks") }.values
        if hooks.contains(where: { looks.look(ofSetup: $0) == .applied }) {
            beforeHooks.formUnion(WorldFacts(model.world, looks: model.looks).liveSessions)
        }
        guard !patch.setup.isEmpty || !patch.providers.isEmpty else { return }
        Task { await refreshSteps() }
    }
}
