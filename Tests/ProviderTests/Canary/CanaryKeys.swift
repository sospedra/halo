import Foundation

/// What Halo's mapping reads from a hook payload (Sources/HaloClaudeCode: Hook.swift, Mapping.swift,
/// Draft.swift, ToolTable.swift). A removed key or a new type on one of these paths breaks the mapping.
/// Any other difference is a note: decoding is tolerant, and Halo ignores a key it does not read.
enum CanaryKeys {
    /// The events with a row in the mapping table. Any other event maps to an unknown event.
    static let mapped: Set<String> = [
        "SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
        "PermissionRequest", "PermissionDenied", "Stop", "StopFailure", "Interrupt", "SubagentStart", "SubagentStop",
        "TeammateIdle", "TaskCreated", "TaskCompleted", "PreCompact", "PostCompact", "CwdChanged",
    ]

    /// Keys of every hook. `session_title` and `agent_id` come only in some payloads.
    static let everyHook: Set<String> = ["hook_event_name", "session_id", "transcript_path", "cwd", "session_title", "agent_id"]

    static let byEvent: [String: Set<String>] = [
        "SessionStart": ["source"],
        "SessionEnd": ["reason"],
        "UserPromptSubmit": ["prompt", "prompt_id"],
        "PreToolUse": ["tool_name", "tool_input", "tool_use_id"],
        "PostToolUse": ["tool_name", "tool_input", "tool_use_id", "tool_response"],
        "PostToolUseFailure": ["tool_name", "tool_input", "tool_use_id", "error"],
        "PermissionRequest": ["tool_name", "tool_input", "permission_suggestions"],
        "Stop": ["session_crons", "session_crons[].next_fire_at"],
        "StopFailure": ["error"],
        "SubagentStart": ["agent_type"],
        "SubagentStop": ["agent_type", "agent_transcript_path"],
        "TeammateIdle": ["teammate_name", "teammate_id"],
        "TaskCreated": ["task_id"],
        "TaskCompleted": ["task_id"],
        "CwdChanged": ["new_cwd"],
    ]

    /// The input and result fields the tool table and the message rows read, per tool.
    static let byTool: [String: Set<String>] = [
        "Bash": ["tool_input.command", "tool_response.stdout"],
        "SendMessage": [
            "tool_input.to", "tool_input.summary", "tool_input.message", "tool_response.success", "tool_response.message",
        ],
        "Agent": ["tool_input.description"],
        "Read": ["tool_input.file_path"],
        "Write": ["tool_input.file_path", "tool_input.content"],
        "Edit": ["tool_input.file_path", "tool_input.old_string", "tool_input.new_string"],
        "NotebookEdit": ["tool_input.notebook_path", "tool_input.new_source"],
        "Grep": ["tool_input.pattern"],
        "Glob": ["tool_input.pattern"],
        "WebFetch": ["tool_input.url"],
        "WebSearch": ["tool_input.query"],
    ]

    static func watched(event: String, tool: String?) -> Set<String> {
        let fields = tool.flatMap { byTool[$0] } ?? []
        return everyHook.union(byEvent[event] ?? []).union(fields)
    }

    /// True when the mapping reads the path or a key inside it.
    static func reads(_ path: String, in watched: Set<String>) -> Bool {
        watched.contains { $0 == path || $0.hasPrefix(path + ".") || $0.hasPrefix(path + "[]") }
    }
}
