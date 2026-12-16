import Foundation
import HaloKit

/// What the inspector card shows for each kind of tool call (§ Permissions, What the inspector card shows).
/// The full tool input makes the richest content. Without it, the card shows what the call itself carries.
public enum AskContent: Sendable, Equatable {
    /// Bash: the command in mono, the working folder, and the agent's description of the command.
    case command(String, folder: String?, description: String?)
    /// Edit and Write: the file path and a unified diff built from the tool input.
    case diff(path: String, lines: [DiffLine], change: LineChange?)
    /// WebFetch: the domain and the full URL.
    case fetch(domain: String, url: String)
    /// A tool server call: server, tool and arguments, folded to one line until opened.
    case serverCall(server: String, tool: String, arguments: String)
    /// Agent: the subagent type and the first lines of its prompt.
    case agent(type: String?, prompt: [String])
    /// Any other tool: its name and its arguments as formatted JSON.
    case other(tool: String, arguments: String)

    /// The lines of an Agent prompt the card shows.
    static let promptLines = 4
    /// The most lines a diff or an argument box shows. The inspector panel scrolls, the card does not.
    public static let shownLines = 16

    /// `input` is the tool input as a JSON object, when the request carries it.
    public static func make(_ call: ToolCall, folder: String?, input: Data? = nil) -> AskContent {
        let fields = input.flatMap(ToolInput.init)
        switch call.verb {
        case .run: return command(call, folder: folder, fields)
        case .write: return diff(call, fields)
        case .fetch: return fetch(call, fields)
        case .call: return serverCall(call, fields)
        case .spawn: return agent(call, fields)
        default: return .other(tool: call.tool, arguments: fields?.formatted ?? call.summary)
        }
    }

    static func command(_ call: ToolCall, folder: String?, _ fields: ToolInput?) -> AskContent {
        .command(fields?.text("command") ?? call.summary, folder: folder, description: fields?.text("description"))
    }

    static func diff(_ call: ToolCall, _ fields: ToolInput?) -> AskContent {
        let path = fields?.text("file_path") ?? fields?.text("notebook_path") ?? call.paths.first ?? call.summary
        return .diff(path: path, lines: fields.map(diffLines) ?? [], change: call.lines)
    }

    /// An edit swaps old text for new. MultiEdit holds several edits. A write or a notebook cell adds its text.
    static func diffLines(_ fields: ToolInput) -> [DiffLine] {
        if let old = fields.raw("old_string"), let new = fields.raw("new_string") {
            return UnifiedDiff.lines(old: old, new: new)
        }
        if let edits = fields.list("edits") {
            return edits.flatMap { diffLines(ToolInput($0)) }
        }
        return UnifiedDiff.added(fields.raw("content") ?? fields.raw("new_source") ?? "")
    }

    /// A fetch with no URL, such as a web search, shows as any other tool.
    static func fetch(_ call: ToolCall, _ fields: ToolInput?) -> AskContent {
        let url = fields?.text("url") ?? call.summary
        guard let domain = URL(string: url)?.host() else { return .other(tool: call.tool, arguments: fields?.formatted ?? call.summary) }
        return .fetch(domain: domain, url: url)
    }

    /// A tool of the form `mcp__<server>__<tool>` shows its own tool name after the server.
    static func serverCall(_ call: ToolCall, _ fields: ToolInput?) -> AskContent {
        let server = call.server ?? call.tool
        let prefix = "mcp__\(server)__"
        let tool = call.tool.hasPrefix(prefix) ? String(call.tool.dropFirst(prefix.count)) : call.tool
        return .serverCall(server: server, tool: tool, arguments: fields?.formatted ?? call.summary)
    }

    static func agent(_ call: ToolCall, _ fields: ToolInput?) -> AskContent {
        let prompt = fields?.text("prompt") ?? call.summary
        let lines = prompt.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        return .agent(type: fields?.text("subagent_type"), prompt: Array(lines.prefix(promptLines)))
    }
}

/// A tool input: a JSON object read with Foundation.
struct ToolInput {
    let object: [String: Any]

    init(_ object: [String: Any]) { self.object = object }

    init?(_ data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.object = object
    }

    /// A string field that is present and not empty.
    func text(_ key: String) -> String? {
        raw(key).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// A string field, empty or not.
    func raw(_ key: String) -> String? {
        object[key] as? String
    }

    func list(_ key: String) -> [[String: Any]]? {
        object[key] as? [[String: Any]]
    }

    /// The whole input as indented JSON with sorted keys.
    var formatted: String {
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension AskContent {
    /// The arguments folded to one line, for a closed tool server call.
    public static func folded(_ arguments: String) -> String {
        arguments.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
    }
}
