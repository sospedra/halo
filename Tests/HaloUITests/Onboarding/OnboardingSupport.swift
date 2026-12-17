import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// A guide over a shell model, with the intents it sends kept in order.
@MainActor final class GuideRig {
    let model = ShellModel(looks: ChartLooks())
    private(set) var sent: [Intent] = []
    var listed: [String: SetupStep] = [:]
    var grant = OnboardingGrant.allowed
    /// What macOS holds for each ask before any prompt. Nil: the person has not answered yet.
    var held: OnboardingGrant?
    private(set) var shown: [NodeID] = []
    /// The asks the guide made of macOS, and the panes of System Settings it opened, in order.
    private(set) var asked: [OnboardingAsk] = []
    private(set) var opened: [OnboardingAsk] = []
    private(set) lazy var guide = OnboardingGuide(
        model: model,
        window: OnboardingWindow(handle: { [weak self] in self?.model.handle($0) }, send: { [weak self] in self?.sent.append($0) }),
        system: system
    )

    private var system: OnboardingSystem {
        var system = OnboardingSystem(
            ask: { [weak self] in self?.answer($0) ?? .unavailable },
            steps: { [weak self] in self?.listed ?? [:] },
            showReadOnly: { [weak self] in self?.shown = $0 }
        )
        system.openSettings = { [weak self] in self?.opened.append($0) }
        system.read = { [weak self] ask in ask == .notifications ? self?.held : nil }
        return system
    }

    private func answer(_ ask: OnboardingAsk) -> OnboardingGrant {
        asked.append(ask)
        return grant
    }

    init(_ world: World) {
        model.show(world)
    }

    /// The values of `onboarding.step` the guide stored, in order.
    var storedSteps: [Int] {
        sent.compactMap { intent in
            guard case .set(let setting) = intent, setting.key == OnboardingFlow.stepKey, case .number(let step) = setting.value else { return nil }
            return Int(step)
        }
    }

    /// The setup switches the guide sent, as "<key>=<on>".
    var switches: [String] {
        sent.compactMap { intent in
            guard case .set(let setting) = intent, setting.key.hasPrefix("setup."), case .bool(let on) = setting.value else { return nil }
            return "\(setting.key)=\(on)"
        }
    }

    func clear() { sent = [] }

    /// The sheet at a step in a window, over a plain sky.
    func screen(_ step: Int) async throws -> ScreenAudit {
        guide.open(at: step)
        await guide.refreshSteps()
        let size = CGSize(width: 900, height: 700)
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: size))
        return ScreenAudit("onboarding \(step)", backdrop: Backdrop(size: size, sky: sky), content: OnboardingLayer(guide: guide))
    }
}

extension ScreenAudit {
    /// The element of a role that reads this name.
    func control(_ role: String, _ name: String) -> AXItem? {
        elements.first { $0.role == role && $0.name == name }
    }

    /// The segment of a choice of the sheet, by the titles of the choice and of the option.
    func segment(_ choice: String, _ option: String) -> AXItem? {
        elements.first { $0.name == choice && $0.role != "AXStaticText" }?.all.first { $0.role == "AXButton" && $0.name == option }
    }

    /// A button by the start of its name, such as "Allow" for "Allow, ⌘↩".
    func button(startingWith name: String) -> AXItem? {
        elements.first { $0.role == "AXButton" && $0.name.hasPrefix(name) }
    }

    /// Sends a key down with ⌘ to the window through the app, as a press of the key does.
    func pressCommand(_ characters: String, code: UInt16) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ) else { return }
        NSApp.sendEvent(event)
    }

    /// Lets the main actor run its tasks until the screen shows what it must. A busy machine gets a few seconds.
    static func settle(until shows: () async -> Bool) async {
        let end = ContinuousClock.now + .seconds(patience)
        while await !shows(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }
}

/// The Worlds and setup steps of the onboarding tests, built on the busy fixture.
enum OnboardingWorlds {
    static let hooks = "claude-code/hooks"
    static let statusLine = "claude-code/statusLine"

    /// The two Claude Code steps as the provider lists them before the first choice.
    static let listed: [String: SetupStep] = [
        hooks: SetupStep(id: "hooks", title: "Claude Code hooks", change: """
            Add to ~/.claude/settings.json:
            {
              "hooks" : {
                "PermissionRequest" : [ { "hooks" : [ { "timeout" : 605, "type" : "command", "command" : "curl -sf -m 600 … || true" } ] } ],
                "SessionStart" : [ { "hooks" : [ { "async" : true, "type" : "command", "command" : "curl -s -m 1 --data-binary @- …" } ] } ],
                "Stop" : [ { "hooks" : [ { "timeout" : 7, "type" : "command", "command" : "curl -s -m 2 -o /dev/null … || true" } ] } ]
              }
            }
            """),
        statusLine: SetupStep(id: "statusLine", title: "Claude Code status line", change: """
            Save the current statusLine command in Halo's config, then set in ~/.claude/settings.json:
            { "statusLine" : { "command" : "halo statusline", "type" : "command" } }
            """),
    ]

    /// A World where chart 13 started both steps and no choice was made yet.
    static func fresh(_ world: World) -> World {
        var next = world
        next.setup = [hooks: "missing", statusLine: "missing"]
        return next
    }

    /// Only the sessions of a World, every one dormant except those named.
    static func outlines(_ world: World, live: Set<String> = []) -> World {
        var next = world
        next.nodes = world.nodes.filter { $0.value.kind == .session }
        next.edges = [:]
        for (id, node) in next.nodes where !live.contains(node.name) { next.nodes[id]?.state = "dormant" }
        return next
    }
}
