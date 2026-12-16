import Foundation
import HaloKit

/// The Claude Code provider. Everything Claude Code does on this Mac arrives as events, with or without hooks.
public struct ClaudeCodeProvider: AgentProvider {
    public let options: ClaudeCodeOptions
    let shared = Shared()

    public init(options: ClaudeCodeOptions) {
        self.options = options
    }

    public var id: ProviderID { Nodes.provider }
    public var displayName: String { "Claude Code" }
    public var capabilities: Capabilities { shared.link.read { $0.link.capabilities } }

    /// The port the hook server listens on while the provider runs.
    public var hookPort: UInt16? { shared.port.read { $0 } }

    /// Starts every source. The stream ends, and every held request passes, when the consumer stops.
    public func events() -> AsyncStream<Event> {
        let engine = Engine(options: options, shared: shared)
        return AsyncStream { continuation in
            let task = Task { await engine.run(into: continuation) }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// decide, deliver, start, resume and ownNotifications come in Phase 2. Interrupt is not offered (decision 9.3).
    public func perform(_ command: Command) async -> CommandResult {
        .unsupported
    }

    public func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        []
    }

    public func owner(of process: ProcessSighting) -> NodeID? {
        nil
    }

    // MARK: - Setup

    /// The steps not applied yet. Only the hooks step exists in this phase.
    public func setupSteps() async -> [SetupStep] {
        let settings = SettingsFile.read(options.paths.settingsFile)
        guard !HookEntries.installed(in: settings, port: entryPort, token: options.token) else { return [] }
        return [HookEntries.step(port: entryPort, token: options.token)]
    }

    public func apply(_ step: SetupStep) async throws {
        guard step.id == HookEntries.stepID else { throw SetupError.unknownStep(step.id) }
        let file = options.paths.settingsFile
        let settings = SettingsFile.read(file)
        let changed = step.undoes
            ? HookEntries.removed(from: settings, token: options.token)
            : HookEntries.merged(into: settings, port: entryPort, token: options.token)
        try SettingsFile.write(changed, to: file)
        refreshLink()
    }

    public func health() async -> [Check] {
        let paths = options.paths
        let facts = LinkFacts.read(paths, port: entryPort, token: options.token, bound: hookPort != nil)
        let binary = paths.binary?.path
        return [
            Check(name: "claude", passed: facts.installed, detail: binary ?? paths.claudeFolder.path, fix: nil),
            Check(name: "hooks", passed: facts.hooksPresent, detail: paths.settingsFile.path, fix: "halo setup hooks"),
            Check(name: "hook policy", passed: !facts.policyBlocks, detail: "user hooks allowed", fix: nil),
            Check(name: "hook server", passed: facts.serverBound, detail: "127.0.0.1:\(hookPort ?? options.port)", fix: nil),
        ]
    }

    /// The port the hook entries name: the configured one, or the bound one when any free port was asked for.
    var entryPort: UInt16 {
        options.port == 0 ? hookPort ?? 0 : options.port
    }

    func refreshLink() {
        let facts = LinkFacts.read(options.paths, port: entryPort, token: options.token, bound: hookPort != nil)
        shared.inbox.read { $0 }?.yield(.link(facts, at: options.now()))
    }
}

public enum SetupError: Error, Equatable {
    case unknownStep(String)
}
