import Foundation
import HaloKit

/// The ids this provider gives to nodes and permissions.
enum Nodes {
    static let provider = ProviderID("claude-code")
    static let core = NodeID("halo/core")
    static let sessionPrefix = "claude-code/session/"
    static let subagentPrefix = "claude-code/subagent/"

    static func session(_ id: String) -> NodeID { NodeID(sessionPrefix + id) }
    static func subagent(_ id: String) -> NodeID { NodeID(subagentPrefix + id) }
    static func teammate(_ id: String) -> NodeID { NodeID("claude-code/teammate/\(id)") }
    static func permission(_ call: String) -> PermissionID { PermissionID("claude-code/permission/\(call)") }

    /// The session id inside a session node id.
    static func sessionID(of node: NodeID) -> String? {
        node.raw.hasPrefix(sessionPrefix) ? String(node.raw.dropFirst(sessionPrefix.count)) : nil
    }

    static func agentID(of node: NodeID) -> String? {
        node.raw.hasPrefix(subagentPrefix) ? String(node.raw.dropFirst(subagentPrefix.count)) : nil
    }
}

/// Whether the provider has announced a session, and how it last left it.
/// This is source bookkeeping, so that one session is announced once. The Session chart owns the state.
enum Presence: Sendable {
    case live, gone, ended
}

/// A PreToolUse with no PostToolUse yet. PermissionRequest pairs with it (decision 9.5).
struct OpenCall: Sendable {
    let id: String
    let tool: String
    let input: JSONValue
    let agent: String
}

struct SessionRecord: Sendable {
    var presence = Presence.live
    var project: String
    var transcript: String?
    var launch = Launch()
    var openCalls: [OpenCall] = []
    var tasksCreated: Set<String> = []
    var tasksDone: Set<String> = []
    var holds: [String: PermissionID] = [:]    // agent key to the request it waits on
    var name: String?
    var nameRank = 0
    var lastSeen: Date
    var goneAt: Date?
}

struct AgentRecord: Sendable {
    var session: String
    var kind: NodeKind
    var ended = false
    var transcript: String?
}

/// One half of a clear: the session that ended with reason clear, or the one that started with source clear.
struct ClearNote: Sendable {
    enum Side: Sendable { case ended, started }
    var side: Side
    var session: String
    var pid: Int32?
    var cwd: String?

    func pairs(with other: ClearNote) -> Bool {
        guard side != other.side else { return false }
        if let pid, let otherPID = other.pid { return pid == otherPID }
        return cwd != nil && cwd == other.cwd
    }
}

/// What the provider remembers between inputs. The mapping rows fold every input over it.
struct Ledger: Sendable {
    static let openCallLimit = 64
    static let clearNoteLimit = 16

    var sessions: [String: SessionRecord] = [:]
    var agents: [String: AgentRecord] = [:]
    var clears: [ClearNote] = []
    var pids: [Int32: String] = [:]               // session process to session id
    var firstUUIDs: [String: [String]] = [:]      // first message UUID of a transcript to the sessions that start with it
    var names: [String: String] = [:]             // session name to session id, for SendMessage targets
    var lastMessages: [NodeID: String] = [:]      // the last assistant message id with usage, per node
    var models: [NodeID: String] = [:]

    func presence(_ session: String) -> Presence? {
        sessions[session]?.presence
    }

    /// The node of an agent inside a session: the session itself, a subagent or a teammate.
    func node(session: String, agent: String) -> NodeID {
        guard !agent.isEmpty else { return Nodes.session(session) }
        return agents[agent]?.kind == .teammate ? Nodes.teammate(agent) : Nodes.subagent(agent)
    }

    mutating func open(_ session: String, project: String, at: Date) {
        guard sessions[session] == nil else {
            sessions[session]?.presence = .live
            return
        }
        sessions[session] = SessionRecord(project: project, lastSeen: at)
    }

    /// Records a name when it ranks at or above the best name so far. True when the shown name changes.
    /// Ranks: 3 the name the person set, 2 the agent's current name, 1 a generated title.
    mutating func rename(_ session: String, to name: String, rank: Int) -> Bool {
        guard let record = sessions[session], rank >= record.nameRank, name != record.name else { return false }
        sessions[session]?.name = name
        sessions[session]?.nameRank = rank
        names[name] = session
        return true
    }

    mutating func addOpenCall(_ call: OpenCall, in session: String) {
        guard var calls = sessions[session]?.openCalls else { return }
        calls.append(call)
        sessions[session]?.openCalls = Array(calls.suffix(Self.openCallLimit))
    }

    mutating func closeCall(_ id: String, in session: String) -> OpenCall? {
        guard let index = sessions[session]?.openCalls.firstIndex(where: { $0.id == id }) else { return nil }
        return sessions[session]?.openCalls.remove(at: index)
    }

    /// The newest open call of the agent that a PermissionRequest is about (decision 9.5).
    func pair(_ session: String, agent: String, tool: String, input: JSONValue) -> String? {
        let calls = sessions[session]?.openCalls.filter { $0.agent == agent && $0.tool == tool } ?? []
        let exact = calls.last { $0.input == input }
        return (exact ?? calls.last)?.id
    }

    func newestOpenCall(_ session: String, tool: String) -> OpenCall? {
        sessions[session]?.openCalls.last { $0.tool == tool }
    }

    mutating func noteFirstUUID(_ uuid: String, of session: String) {
        guard !(firstUUIDs[uuid] ?? []).contains(session) else { return }
        firstUUIDs[uuid, default: []].append(session)
    }

    /// The session a resumed or forked copy came from: the most recent other session whose transcript starts the same way.
    func source(startingWith uuid: String, excluding session: String) -> String? {
        let candidates = (firstUUIDs[uuid] ?? []).filter { $0 != session && sessions[$0] != nil }
        return candidates.max { (sessions[$0]?.lastSeen ?? .distantPast) < (sessions[$1]?.lastSeen ?? .distantPast) }
    }

    /// Pairs one half of a clear with the other half. Returns the cleared session and its successor.
    mutating func pairClear(_ note: ClearNote) -> (old: String, new: String)? {
        guard let index = clears.firstIndex(where: { $0.pairs(with: note) }) else {
            clears = Array((clears + [note]).suffix(Self.clearNoteLimit))
            return nil
        }
        let other = clears.remove(at: index)
        return note.side == .started ? (other.session, note.session) : (note.session, other.session)
    }
}
