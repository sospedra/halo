import Foundation
import HaloKit

/// The Claude Code provider. Everything Claude Code does on this Mac arrives as events, with or without hooks.
public struct ClaudeCodeProvider: AgentProvider {
    public let options: ClaudeCodeOptions
    let shared = Shared()
    let claims = ClaimBook()
    let pages = PageBook()

    public init(options: ClaudeCodeOptions) {
        self.options = options
    }

    public var id: ProviderID { Nodes.provider }
    public var displayName: String { "Claude Code" }
    public var capabilities: Capabilities { shared.link.read { $0.link.capabilities } }

    /// The port the hook server listens on while the provider runs.
    public var hookPort: UInt16? { shared.port.read { $0 } }

    /// Starts every source. The stream ends, and every held request passes, when the consumer stops.
    /// Halo's own hook entries move to this run's port first, so the first listing of the setup steps finds them.
    public func events() -> AsyncStream<Event> {
        moveHooks()
        let engine = Engine(options: options, shared: shared)
        return AsyncStream { continuation in
            let task = Task { await engine.run(into: continuation) }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// decide, deliver, start, resume and ownNotifications come in Phase 2. Interrupt is not offered (decision 9.3).
    public func perform(_ command: Command) async -> CommandResult {
        switch command {
        case let .decide(id, decision): await performDecide(id, decision)
        case let .deliver(node, text): await performDeliver(node, text: text)
        case let .start(project, prompt, name): await performStart(project, prompt: prompt, name: name)
        case let .resume(node, prompt): await performResume(node, prompt: prompt)
        case .interrupt, .end: .unsupported
        case let .ownNotifications(own): await performOwnNotifications(own)
        }
    }

    /// C4: the newest items first, read tail first. A session outside the index opens on demand, never indexed.
    public func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        guard let source = transcriptSource(node) else { return [] }
        return TranscriptPages.page((source.url, source.filter), page, book: pages)
    }

    /// The bytes that `transcript(_:_:)` took from disk since the provider started.
    public var transcriptBytesRead: UInt64 { pages.bytesRead }

    /// § Process ownership with decision 9.18, in Ownership.swift.
    public func owner(of process: ProcessSighting) -> NodeID? {
        claim(process)
    }

    // MARK: - Setup

    /// The steps not applied yet: the hooks, then the status line tap.
    public func setupSteps() async -> [SetupStep] {
        let settings = SettingsFile.read(options.paths.settingsFile)
        let hooks = HookEntries.installed(in: settings, port: entryPort, token: options.token)
            ? nil : HookEntries.step(port: entryPort, token: options.token)
        return [hooks, statusLine.step()].compactMap { $0 }
    }

    /// The status line step, on the settings file and Halo's config of the same home folder.
    var statusLine: StatusLineSetup {
        let home = options.paths.claudeFolder.deletingLastPathComponent()
        var setup = StatusLineSetup(settingsFile: options.paths.settingsFile, configFile: HaloConfig.file(home: home))
        setup.port = entryPort
        setup.token = options.token
        return setup
    }

    /// At launch: the hook entries an older build wrote for its port take the port of this run, in one safe edit.
    /// A settings file with no entry of Halo, such as one whose hooks step is off, is not written. A session that
    /// runs keeps the old address until it restarts, and is read-only until then, as one that started before the hooks.
    /// A file Halo may not write stays as it is, and the hooks step lists as missing with the reason on Retry.
    func moveHooks() {
        guard options.port != 0 else { return }
        let address = HookAddress(port: options.port, token: options.token)
        try? SettingsFile.edit(options.paths.settingsFile) { fields in
            fields = HookEntries.moved(.object(fields), to: address).object ?? fields
        }
    }

    public func apply(_ step: SetupStep) async throws {
        if step.id == StatusLineSetup.stepID { return try statusLine.apply(step) }
        guard step.id == HookEntries.stepID else { throw SetupError.unknownStep(step.id) }
        try SettingsFile.edit(options.paths.settingsFile) { fields in
            let settings = options.retiredTokens.reduce(JSONValue.object(fields)) { HookEntries.removed(from: $0, token: $1) }
            let changed = step.undoes
                ? HookEntries.removed(from: settings, token: options.token)
                : HookEntries.merged(into: settings, port: entryPort, token: options.token)
            fields = changed.object ?? fields
        }
        refreshLink()
    }

    public func health() async -> [Check] {
        let paths = options.paths
        let facts = LinkFacts.read(paths, HookAddress(port: entryPort, token: options.token), bound: hookPort != nil)
        let binary = paths.binary?.path
        return [
            Check(name: "claude", passed: facts.installed, detail: binary ?? paths.claudeFolder.path, fix: nil),
            Check(name: "hooks", passed: facts.hooksPresent, detail: paths.settingsFile.path, fix: "halo setup hooks"),
            Check(name: "hook policy", passed: !facts.policyBlocks, detail: "user hooks allowed", fix: nil),
            Check(name: "hook server", passed: facts.serverBound, detail: "127.0.0.1:\(hookPort ?? options.port)", fix: nil),
            recentHook(),
        ]
    }

    /// § Doctor checks: a hook arrived within the last minute while a session is live. An idle session sends no
    /// hooks, so the check fails only when a live session wrote to its transcript and no hook came within a minute.
    func recentHook() -> Check {
        let hook = shared.lastHook.read { $0 }
        let ago = hook.map { "the last hook arrived \(HookAge.text(options.now().timeIntervalSince($0))) ago" }
        guard let written = shared.activity.read({ $0 }) else {
            return Check(name: "recent hook", passed: true, detail: ago ?? "no live session wrote since Halo started")
        }
        let reported = hook.map { $0 >= written.addingTimeInterval(-60) } ?? false
        let detail = reported ? ago ?? "" : "a session wrote to its transcript, and no hook came within a minute"
        return Check(name: "recent hook", passed: reported, detail: detail, fix: "halo setup hooks")
    }

    /// The port the hook entries name: the configured one, or the bound one when any free port was asked for.
    var entryPort: UInt16 {
        options.port == 0 ? hookPort ?? 0 : options.port
    }

    func refreshLink() {
        let facts = LinkFacts.read(options.paths, HookAddress(port: entryPort, token: options.token), bound: hookPort != nil)
        shared.inbox.read { $0 }?.yield(.link(facts, at: options.now()))
    }
}

// MARK: - Transcripts

extension ClaudeCodeProvider {
    struct TranscriptSource {
        let url: URL
        let filter: LineFilter
    }

    /// C4 resolves a subagent's transcript in order: the path of its hook payload, a file under the parent
    /// session's folder whose first line carries its id, then the parent's own sidechain lines.
    func transcriptSource(_ node: NodeID) -> TranscriptSource? {
        if let session = Nodes.sessionID(of: node) { return sessionFile(session).map { TranscriptSource(url: $0, filter: .session) } }
        guard let agent = Nodes.agentID(of: node) else { return nil }
        let (known, session) = shared.owners.read { ($0.transcripts[agent], $0.agentSessions[agent]) }
        if let known, FileManager.default.fileExists(atPath: known) { return TranscriptSource(url: URL(filePath: known), filter: .whole) }
        guard let session, let parent = sessionFile(session) else { return nil }
        let folder = parent.deletingPathExtension().appending(path: "subagents")
        if let file = TranscriptHead.file(in: folder, agent: agent) { return TranscriptSource(url: file, filter: .whole) }
        return TranscriptSource(url: parent, filter: .agent(agent))
    }

    /// The transcript of a session: the indexed path, or a search of the projects folders.
    func sessionFile(_ session: String) -> URL? {
        if let path = shared.owners.read({ $0.transcripts[session] }), FileManager.default.fileExists(atPath: path) {
            return URL(filePath: path)
        }
        let manager = FileManager.default
        let projects = options.paths.projectsFolders.flatMap { root in
            ((try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
        }
        return projects.map { $0.appending(path: "\(session).jsonl") }.first { manager.fileExists(atPath: $0.path) }
    }
}

/// The age of the last hook as doctor words it: 45 s, then 5 min, then 3 h, then 2 d, as the usage capsule
/// words the age of a reading.
enum HookAge {
    static func text(_ seconds: TimeInterval) -> String {
        let whole = Int(max(seconds, 0).rounded())
        let minutes = whole / 60
        if whole < 60 { return "\(whole) s" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 48 * 60 { return "\(minutes / 60) h" }
        return "\(minutes / (24 * 60)) d"
    }
}

public enum SetupError: Error, Equatable {
    case unknownStep(String)
}
