import Darwin
import Foundation
import HaloKit

/// § Process ownership with decision 9.18. A claude process is claimed from its socket file name, so the tracker
/// tracks every session's PID. Any other process is claimed in this order: by the inbox socket in its environment,
/// else by its parent chain, else by the process group it shares as an orphan.
extension ClaudeCodeProvider {
    static let socketVariable = "CLAUDE_CODE_MESSAGING_SOCKET"
    static let configVariable = "CLAUDE_CONFIG_DIR"

    func claim(_ process: ProcessSighting) -> NodeID? {
        watchConfigFolder(of: process)
        let found = agentClaim(process) ?? environmentClaim(process) ?? parentClaim(process) ?? groupClaim(process)
        claims.record(process.pid, found)
        return found?.owner
    }

    /// A process that sets CLAUDE_CONFIG_DIR adds that folder's transcripts to the watch list.
    private func watchConfigFolder(of process: ProcessSighting) {
        guard let config = process.environment[Self.configVariable], !config.isEmpty else { return }
        shared.sources.read { $0 }?.add(projects: URL(filePath: config).appending(path: "projects"))
    }

    /// The claude process itself: its PID names a socket file of a live session. A socket file can outlive
    /// a crashed session, and another program can take its PID again, so only a claude process counts.
    private func agentClaim(_ process: ProcessSighting) -> Claim? {
        guard Self.isClaude(process) else { return nil }
        let socket = options.paths.socketFolders.map { $0.appending(path: "\(process.pid).sock").path }
            .first { FileManager.default.fileExists(atPath: $0) }
        guard let socket, let session = session(ofSocket: socket) else { return nil }
        return Claim(owner: Nodes.session(session), session: session, isAgent: true)
    }

    /// The claude binary, or a runtime such as node that runs the claude script.
    /// The tracker asks this of every new process on the Mac, so the name comes from the text of the path:
    /// a URL of a relative path reads the working folder from the system each time.
    static func isClaude(_ process: ProcessSighting) -> Bool {
        let names = [Substring(process.command)] + process.arguments.prefix(2).map { $0.split(separator: "/").last ?? "" }
        return names.contains("claude")
    }

    /// Claude Code exports its socket to every Bash command, and a daemonized child keeps it.
    /// A subagent's command, or a parent that a subagent owns, names the subagent.
    private func environmentClaim(_ process: ProcessSighting) -> Claim? {
        guard let socket = process.environment[Self.socketVariable], !socket.isEmpty,
              let session = session(ofSocket: socket) else { return nil }
        let inherited = process.parent.flatMap(claims.claim(of:)).flatMap { $0.session == session ? $0.owner : nil }
        let owner = subagent(of: process, in: session) ?? inherited ?? Nodes.session(session)
        return Claim(owner: owner, session: session)
    }

    /// A child takes its parent's owner. The shell of a Bash call, a direct child of claude, names its subagent.
    private func parentClaim(_ process: ProcessSighting) -> Claim? {
        guard let parent = process.parent, let claim = claims.claim(of: parent) else { return nil }
        let owner = claim.isAgent ? subagent(of: process, in: claim.session) ?? claim.owner : claim.owner
        return Claim(owner: owner, session: claim.session)
    }

    /// An orphan that launchd adopted keeps the process group of the shell that started it.
    private func groupClaim(_ process: ProcessSighting) -> Claim? {
        guard process.parent == 1 else { return nil }
        let group = getpgid(process.pid)
        guard group > 1, let claim = claims.claim(ofGroup: group) else { return nil }
        return Claim(owner: claim.owner, session: claim.session)
    }

    /// The session of an inbox socket. A session that no source saw yet is read from its session file and announced.
    func session(ofSocket socket: String) -> String? {
        let pid = PID.parse(URL(filePath: socket).deletingPathExtension().lastPathComponent)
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
}

/// Who owns a claimed process, and the session it runs under.
struct Claim: Sendable, Equatable {
    var owner: NodeID
    var session: String
    var isAgent = false
}

/// The processes the provider claimed, for the parent chain and the process group rules.
/// A new sighting of a PID replaces what the book held for it, so a reused PID never inherits an old owner.
final class ClaimBook: Sendable {
    private struct Book {
        var claims: [Int32: Claim] = [:]
        var groups: [Int32: Claim] = [:]
    }

    /// Past this many claims, the book drops the processes that are gone.
    private static let pruneAt = 4096
    private let book = Locked(Book())

    func claim(of pid: Int32) -> Claim? {
        book.read { $0.claims[pid] }
    }

    func claim(ofGroup group: Int32) -> Claim? {
        book.read { $0.groups[group] }
    }

    /// The first process claimed in a group claims the group. A group outlives its leader while members remain.
    func record(_ pid: Int32, _ claim: Claim?) {
        let group = claim == nil ? 0 : getpgid(pid)
        book.write { book in
            book.claims[pid] = claim
            if let claim, group > 1, book.groups[group] == nil { book.groups[group] = claim }
            guard book.claims.count > Self.pruneAt else { return }
            book.claims = book.claims.filter { Self.isAlive($0.key) }
            book.groups = book.groups.filter { killpg($0.key, 0) == 0 || errno == EPERM }
        }
    }

    private static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
