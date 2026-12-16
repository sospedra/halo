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
        switch command {
        case let .decide(id, decision): await performDecide(id, decision)
        case let .deliver(node, text): await performDeliver(node, text: text)
        case let .start(project, prompt, name): await performStart(project, prompt: prompt, name: name)
        case let .resume(node, prompt): await performResume(node, prompt: prompt)
        case .interrupt: .unsupported
        case let .ownNotifications(own): await performOwnNotifications(own)
        }
    }

    /// C4: the newest items first, read tail first. A session outside the index opens on demand, never indexed.
    public func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        guard let source = transcriptSource(node) else { return [] }
        return TranscriptPages.page(source.url, page, filter: source.filter)
    }

    /// § Process ownership: a process whose environment names an inbox socket belongs to that socket's session,
    /// or to the subagent whose open Bash call started it. A process that sets CLAUDE_CONFIG_DIR adds that
    /// folder's transcripts to the watch list.
    public func owner(of process: ProcessSighting) -> NodeID? {
        if let config = process.environment["CLAUDE_CONFIG_DIR"], !config.isEmpty {
            shared.sources.read { $0 }?.add(projects: URL(filePath: config).appending(path: "projects"))
        }
        guard let socket = process.environment["CLAUDE_CODE_MESSAGING_SOCKET"], !socket.isEmpty,
              let session = session(ofSocket: socket) else { return nil }
        return subagent(of: process, in: session) ?? Nodes.session(session)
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
        let facts = LinkFacts.read(paths, HookAddress(port: entryPort, token: options.token), bound: hookPort != nil)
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
        let facts = LinkFacts.read(options.paths, HookAddress(port: entryPort, token: options.token), bound: hookPort != nil)
        shared.inbox.read { $0 }?.yield(.link(facts, at: options.now()))
    }
}

// MARK: - Owners and transcripts

extension ClaudeCodeProvider {
    /// The session of an inbox socket. A session that no source saw yet is read from its session file and announced.
    func session(ofSocket socket: String) -> String? {
        let pid = Int32(URL(filePath: socket).deletingPathExtension().lastPathComponent)
        let known = shared.owners.read { index in index.sockets[socket] ?? pid.flatMap { index.pids[$0] } }
        if let known { return known }
        guard let pid, let file = SessionFile.read(options.paths.sessionsFolder, pid: pid) else { return nil }
        shared.owners.write { index in
            index.pids[pid] = file.sessionId
            index.sockets[socket] = file.sessionId
        }
        let sighting = SocketSighting(pid: pid, path: socket, file: file)
        shared.inbox.read { $0 }?.yield(.sockets(SocketChange(appeared: [sighting], at: options.now())))
        return file.sessionId
    }

    /// § Process ownership 7: Claude Code starts one shell per Bash call, with the command in its arguments.
    func subagent(of process: ProcessSighting, in session: String) -> NodeID? {
        let commands = shared.owners.read { $0.agentCommands[session] ?? [:] }
        let line = process.arguments.joined(separator: " ")
        return commands.sorted { $0.key < $1.key }.first { !$0.value.isEmpty && line.contains($0.value) }.map { Nodes.subagent($0.key) }
    }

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

public enum SetupError: Error, Equatable {
    case unknownStep(String)
}
