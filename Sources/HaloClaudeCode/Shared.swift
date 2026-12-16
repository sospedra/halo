import Foundation
import HaloKit

/// A value behind a lock, for state that a synchronous call such as `owner(of:)` reads while the provider runs.
final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func read<Result>(_ body: (Value) -> Result) -> Result {
        lock.withLock { body(value) }
    }

    @discardableResult
    func write<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.withLock { body(&value) }
    }
}

/// The answer the hook server gives to a held PermissionRequest.
enum HeldReply: Sendable, Equatable {
    case pass                   // 204 with no body: Claude Code shows its own dialog
    case decision(Data)         // 200 with the hookSpecificOutput JSON. Phase 2 builds it (C6)
}

/// One held PermissionRequest connection. The first answer wins.
final class Hold: @unchecked Sendable {
    private let lock = NSLock()
    private var reply: HeldReply?
    private var waiter: CheckedContinuation<HeldReply, Never>?

    func answer(_ reply: HeldReply) {
        let waiter: CheckedContinuation<HeldReply, Never>? = lock.withLock {
            guard self.reply == nil else { return nil }
            self.reply = reply
            defer { self.waiter = nil }
            return self.waiter
        }
        waiter?.resume(returning: reply)
    }

    func wait() async -> HeldReply {
        await withCheckedContinuation { continuation in
            let ready: HeldReply? = lock.withLock {
                if reply == nil { waiter = continuation }
                return reply
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}

/// Held requests by permission id, so that a later step can answer one.
final class HoldBook: Sendable {
    private let holds = Locked<[PermissionID: Hold]>([:])

    func bind(_ id: PermissionID, _ hold: Hold) {
        let previous = holds.write { $0.updateValue(hold, forKey: id) }
        previous?.answer(.pass)
    }

    /// Answers a held request. False when it is no longer held.
    @discardableResult
    func answer(_ id: PermissionID, _ reply: HeldReply) -> Bool {
        guard let hold = holds.write({ $0.removeValue(forKey: id) }) else { return false }
        hold.answer(reply)
        return true
    }

    /// Passes the request only if this same hold still waits on it.
    func expire(_ id: PermissionID, _ hold: Hold) {
        let current = holds.write { book -> Hold? in
            guard book[id] === hold else { return nil }
            return book.removeValue(forKey: id)
        }
        current?.answer(.pass)
    }

    func passAll() {
        let all = holds.write { book -> [Hold] in
            defer { book = [:] }
            return Array(book.values)
        }
        for hold in all { hold.answer(.pass) }
    }

    var count: Int { holds.read(\.count) }
}

/// What synchronous calls need to know about live sessions: which process and socket belong to which session,
/// and where each transcript lives.
struct OwnerIndex: Sendable {
    var pids: [Int32: String] = [:]                 // session process to session id
    var sockets: [String: String] = [:]             // inbox socket path to session id
    var transcripts: [String: String] = [:]         // session id or agent id to its transcript path
    var agentSessions: [String: String] = [:]       // agent id to its session id
    var agentCommands: [String: [String: String]] = [:]  // session id to the open Bash commands of its subagents
    var tokens: [String: String] = [:]              // session id to its inbox token, from the SessionStart command hook
}

extension OwnerIndex {
    mutating func update(_ session: String, from ledger: Ledger) {
        guard let record = ledger.sessions[session] else { return }
        for (pid, owner) in ledger.pids where owner == session { pids[pid] = session }
        if let socket = record.launch.socket { sockets[socket] = session }
        if let token = record.launch.token { tokens[session] = token }
        if let path = record.transcript { transcripts[session] = path }
        for (agent, entry) in ledger.agents where entry.session == session { note(agent, entry) }
        agentCommands[session] = Self.commands(record.openCalls)
    }

    private mutating func note(_ agent: String, _ entry: AgentRecord) {
        agentSessions[agent] = entry.session
        if let path = entry.transcript { transcripts[agent] = path }
    }

    /// The open Bash commands of a session's subagents, by agent id.
    static func commands(_ calls: [OpenCall]) -> [String: String] {
        let pairs = calls.filter { !$0.shape.agent.isEmpty && $0.shape.tool == "Bash" }
            .compactMap { call in call.shape.input.text("command").map { (call.shape.agent, $0) } }
        return Dictionary(pairs, uniquingKeysWith: { $1 })
    }
}
