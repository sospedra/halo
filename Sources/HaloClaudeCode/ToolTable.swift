import Foundation
import HaloKit

/// The second small table of the mapping: how a Claude Code tool call reads for people.
enum ToolTable {
    static let verbs: [String: ToolVerb] = [
        "Bash": .run,
        "Read": .read,
        "Edit": .write, "Write": .write, "NotebookEdit": .write,
        "Grep": .search, "Glob": .search,
        "WebFetch": .fetch, "WebSearch": .fetch,
        "Agent": .spawn,
        "SendMessage": .message,
    ]

    /// The input field that names what a tool works on, per tool.
    static let subjects: [String: String] = [
        "Bash": "command",
        "Read": "file_path", "Edit": "file_path", "Write": "file_path",
        "NotebookEdit": "notebook_path",
        "Grep": "pattern", "Glob": "pattern",
        "WebFetch": "url", "WebSearch": "query",
        "Agent": "description",
        "SendMessage": "summary",
    ]

    /// Input fields that hold files the call reads or writes.
    static let pathFields = ["file_path", "notebook_path"]

    /// Fields tried in order for a tool the table does not know.
    static let fallbackSubjects = ["description", "file_path", "path", "command", "query", "url", "pattern", "prompt", "message"]

    static func verb(_ tool: String) -> ToolVerb {
        if server(tool) != nil { return .call }
        return verbs[tool] ?? .other
    }

    /// The server of a call of the form `mcp__<server>__<tool>`.
    static func server(_ tool: String) -> String? {
        let parts = tool.components(separatedBy: "__")
        guard parts.count >= 3, parts[0] == "mcp", !parts[1].isEmpty else { return nil }
        return parts[1]
    }

    static func summary(_ tool: String, _ input: JSONValue) -> String {
        let keys = subjects[tool].map { [$0] + fallbackSubjects } ?? fallbackSubjects
        let text = keys.lazy.compactMap { input.text($0) }.first ?? tool
        return Line.first(text)
    }

    static func paths(_ input: JSONValue) -> [String] {
        pathFields.compactMap { input.text($0) }
    }

    static func call(id: String, tool: String, input: JSONValue, by: NodeID?) -> ToolCall {
        ToolCall(
            id: ToolCallID(id), tool: tool, verb: verb(tool), summary: summary(tool, input),
            server: server(tool), paths: paths(input), by: by
        )
    }

    /// One line for a finished call.
    static func outcome(_ response: JSONValue?) -> String {
        if let text = response?.string { return Line.first(text) }
        let keys = ["stdout", "message", "result"]
        let text = keys.lazy.compactMap { response?.text($0) }.first
        return text.map { Line.first($0) } ?? "done"
    }
}
