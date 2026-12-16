import Foundation
import HaloKit

/// What the SessionStart command hook adds in its query: the session's PID, inbox socket and inbox token.
public struct Launch: Sendable, Equatable {
    public var pid: Int32?
    public var socket: String?
    public var token: String?

    public init(pid: Int32? = nil, socket: String? = nil, token: String? = nil) {
        self.pid = pid
        self.socket = socket
        self.token = token
    }
}

/// The door a hook payload came through.
public enum HookRoute: Sendable, Equatable {
    case http                  // POST /h/<token>
    case command(Launch)       // POST /s/<token>, the SessionStart command hook
}

/// One hook payload as Claude Code sent it, with the moment it arrived.
struct Hook: Sendable {
    let name: String
    let at: Date
    let body: JSONValue
    let raw: Data
    let launch: Launch?
    var firstUUID: String?     // the first message UUID of the session's transcript, for resume and fork links

    init?(raw: Data, at: Date, route: HookRoute) {
        guard let body = JSONValue.parse(raw), let name = body.text("hook_event_name") else { return nil }
        self.name = name
        self.at = at
        self.body = body
        self.raw = raw
        if case .command(let launch) = route { self.launch = launch } else { self.launch = nil }
    }

    var session: String? { body.text("session_id") }
    var agent: String? { body.text("agent_id") }
    var cwd: String? { body.text("cwd") }
    var toolUseID: String? { body.text("tool_use_id") }
    var toolName: String { body.text("tool_name") ?? "" }
    var toolInput: JSONValue { body["tool_input"] ?? .object([:]) }
    var prompt: String { body["prompt"]?.string ?? "" }
    var isTaskNotification: Bool { prompt.hasPrefix("<task-notification>") }
    var milliseconds: Int64 { Int64((at.timeIntervalSince1970 * 1000).rounded()) }

    /// The key of the agent inside its session: empty for the session's own agent.
    var agentKey: String { agent ?? "" }
}

/// Text helpers shared by the mapping rows.
enum Line {
    /// The first non-empty line, trimmed and cut to `limit` characters.
    static func first(_ text: String, limit: Int = 160) -> String {
        let line = text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }

    /// The text between `<tag>` and `</tag>`, when the tag is present.
    static func tagged(_ tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"),
              let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else { return nil }
        return String(text[open.upperBound..<close.lowerBound])
    }

    /// The last path component of a folder, as a name hint.
    static func folderName(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return URL(filePath: path).lastPathComponent
    }
}
