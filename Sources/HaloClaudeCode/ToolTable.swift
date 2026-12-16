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

    static func call(id: String, tool: String, input: JSONValue) -> ToolCall {
        ToolCall(
            id: ToolCallID(id), tool: tool, verb: verb(tool), summary: summary(tool, input),
            server: server(tool), paths: paths(input), lines: lines(tool, input)
        )
    }

    /// C-1: the lines a write call adds and removes, read from its input. A Write adds its whole content,
    /// an Edit swaps old_string for new_string, a NotebookEdit adds its new source.
    static func lines(_ tool: String, _ input: JSONValue) -> LineChange? {
        let count = { (key: String) in lineCount(input.text(key)) }
        switch tool {
        case "Write": return LineChange(added: count("content"), removed: 0)
        case "Edit": return LineChange(added: count("new_string"), removed: count("old_string"))
        case "NotebookEdit": return input.text("edit_mode") == "delete" ? nil : LineChange(added: count("new_source"), removed: 0)
        default: return nil
        }
    }

    static func lineCount(_ text: String?) -> Int {
        guard let text, !text.isEmpty else { return 0 }
        let breaks = text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
        return text.hasSuffix("\n") ? breaks : breaks + 1
    }

    /// One line for a finished call.
    static func outcome(_ response: JSONValue?) -> String {
        if let text = response?.string { return Line.first(text) }
        let keys = ["stdout", "message", "result"]
        let text = keys.lazy.compactMap { response?.text($0) }.first
        return text.map { Line.first($0) } ?? "done"
    }
}

extension ToolCall {
    /// The same call, made by a subagent.
    func made(by node: NodeID) -> ToolCall {
        var call = self
        call.by = node
        return call
    }
}
