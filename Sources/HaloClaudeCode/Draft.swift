import Foundation
import HaloKit

/// Event ids, as § Storage and restart › Event id asks: a key plus the event kind.
/// The key is the tool_use_id or the prompt_id when the input has one. Otherwise it is a hash of the session,
/// the agent, the source name and the moment. M0 shows prompt_id on every hook of a turn, and on a message
/// queued during the turn, so only UserPromptSubmit keys on it, together with a hash of its text.
enum EventKey {
    static func label(_ kind: EventKind) -> String {
        guard case .measured(let reading) = kind else { return kind.name }
        return "measured." + readingName(reading)
    }

    static func readingName(_ reading: Reading) -> String {
        switch reading {
        case .name: "name"
        case .agentName: "agentName"
        case .title: "title"
        case .pid: "pid"
        case .model: "model"
        case .folder: "folder"
        case .branch: "branch"
        case .review: "review"
        case .tokens: "tokens"
        case .context: "context"
        case .cost: "cost"
        case .estimatedCost: "estimatedCost"
        case .transcript: "transcript"
        case .tasks: "tasks"
        case .lines: "lines"
        case .ports: "ports"
        case .compacting: "compacting"
        case .terminal: "terminal"
        }
    }

    static func hashed(_ parts: [String]) -> String {
        String(SHA1.hex(parts.joined(separator: "|")).prefix(24))
    }

    static func base(_ hook: Hook) -> String {
        if hook.name == "UserPromptSubmit", !hook.isTaskNotification, let prompt = hook.body.text("prompt_id") {
            return "prompt:" + prompt + ":" + hashed([hook.prompt]).prefix(8)
        }
        if let tool = hook.toolUseID { return "tool:" + tool }
        // The payload joins the hash, so two hooks of one session in the same millisecond keep two ids.
        let parts = [hook.session ?? "", hook.agentKey, hook.name, String(hook.milliseconds), String(decoding: hook.raw, as: UTF8.self)]
        return "hook:" + hashed(parts)
    }
}

/// The events that one input produces, in order, with their ids.
struct Draft: Sendable {
    let base: String
    var home: NodeID                     // the node the input is about. Events on other nodes name theirs in the id
    let at: Date
    var events: [Event] = []
    var held: PermissionID?              // the request this input holds open
    var released: [PermissionID] = []    // held requests to pass now
    var fresh = false                    // the input announced its session for the first time

    init(base: String, home: NodeID, at: Date) {
        self.base = base
        self.home = home
        self.at = at
    }

    mutating func add(_ kind: EventKind, on subject: NodeID, key: String? = nil) {
        let root = key ?? base
        let suffix = subject == home ? "" : "@" + subject.raw
        let id = EventID(root + "/" + EventKey.label(kind) + suffix)
        events.append(Event(id: id, at: at, provider: Nodes.provider, subject: subject, kind: kind))
    }
}
