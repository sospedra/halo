import HaloKit
import HaloUI

/// A guide over a shell model, with the intents it sends kept in order.
@MainActor final class GuideRig {
    let model = ShellModel(looks: ChartLooks())
    private(set) var sent: [Intent] = []
    var listed: [String: SetupStep] = [:]
    var grant = OnboardingGrant.allowed
    private(set) var shown: [NodeID] = []
    private(set) lazy var guide = OnboardingGuide(
        model: model,
        window: OnboardingWindow(handle: { [weak self] in self?.model.handle($0) }, send: { [weak self] in self?.sent.append($0) }),
        system: OnboardingSystem(
            ask: { [weak self] _ in self?.grant ?? .unavailable },
            steps: { [weak self] in self?.listed ?? [:] },
            showReadOnly: { [weak self] in self?.shown = $0 }
        )
    )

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
                "PermissionRequest" : [ { "hooks" : [ { "timeout" : 600, "type" : "http", "url" : "http://127.0.0.1:47600/h/…" } ] } ],
                "SessionStart" : [ { "hooks" : [ { "async" : true, "type" : "command", "command" : "curl -s -m 1 --data-binary @- …" } ] } ],
                "Stop" : [ { "hooks" : [ { "timeout" : 2, "type" : "http", "url" : "http://127.0.0.1:47600/h/…" } ] } ]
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
