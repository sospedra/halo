import Foundation

extension Risk {
    /// Low, or high with the rule that matched. A pure function over the rule table below.
    /// `folder` is the project folder of the asking session. `extra` holds the person's own patterns,
    /// which match the summary of any call. They add rules and never remove a built-in one.
    public static func classify(_ call: ToolCall, folder: String? = nil, extra: [String] = []) -> Risk {
        let rule = match(call, folder: folder) ?? extra.first { matches(call.summary, $0, caseless: false) }.map { "custom: \($0)" }
        return rule.map { .high(rule: $0) } ?? .low
    }

    static func match(_ call: ToolCall, folder: String?) -> String? {
        switch call.verb {
        case .run: commands.first { matches(call.summary, $0.pattern, caseless: $0.caseless) }?.label
        case .write: (call.paths.isEmpty ? [call.summary] : call.paths).lazy.compactMap { path(rule: $0, folder) }.first
        case .call: matches(call.tool, "delete|drop|destroy|purge", caseless: true) ? "server tool that deletes" : nil
        default: nil
        }
    }

    static func matches(_ text: String, _ pattern: String, caseless: Bool) -> Bool {
        let options: String.CompareOptions = caseless ? [.regularExpression, .caseInsensitive] : .regularExpression
        return text.range(of: pattern, options: options) != nil
    }

    struct Rule {
        let label: String
        let pattern: String
        var caseless = false
    }

    /// Command rules. A command word starts the line or follows a space, a separator or a bracket.
    static let word = #"(^|[\s;&|(])"#
    static let commands = [
        Rule(label: "rm with -r or -f", pattern: word + #"rm\s+([^\s;&|]+\s+)*(-[a-zA-Z]*[rRf]|--recursive|--force)"#),
        Rule(label: "git push with --force", pattern: #"\bgit\s+push\b[^;&|]*\s(--force(-with-lease)?|-f)\b"#),
        Rule(label: "git reset --hard", pattern: #"\bgit\s+reset\b[^;&|]*\s--hard\b"#),
        Rule(label: "git clean -f", pattern: #"\bgit\s+clean\b[^;&|]*\s-[a-zA-Z]*f"#),
        Rule(label: "sudo", pattern: word + #"sudo\b"#),
        Rule(label: "chmod or chown -R", pattern: #"\bch(mod|own)\s+([^\s;&|]+\s+)*-[a-zA-Z]*R"#),
        Rule(label: "dd", pattern: word + #"dd(\s|$)"#),
        Rule(label: "mkfs", pattern: #"\bmkfs(\.[a-z0-9]+)?\b"#),
        Rule(label: "diskutil erase", pattern: #"\bdiskutil\s+erase"#),
        Rule(label: "a download piped into a shell", pattern: #"\b(curl|wget)\b[^;&]*\|\s*(sudo\s+)?(ba|z|da|k|fi)?sh\b"#),
        Rule(label: "kill -9 -1", pattern: #"\bkill\s+-(9|KILL|SIGKILL)\s+-1\b"#),
        Rule(label: "killall", pattern: #"\bkillall\b"#),
        Rule(label: "SQL DROP", pattern: #"\bDROP\s+(TABLE|DATABASE|SCHEMA|INDEX|VIEW)\b"#, caseless: true),
        Rule(label: "SQL TRUNCATE", pattern: #"\bTRUNCATE\b"#, caseless: true),
        Rule(label: "SQL DELETE with no WHERE", pattern: #"\bDELETE\s+FROM\s+(?![^;]*\bWHERE\b)"#, caseless: true),
        Rule(label: "npm publish", pattern: #"\bnpm\s+publish\b"#),
        Rule(label: "cargo publish", pattern: #"\bcargo\s+publish\b"#),
        Rule(label: "gh release create", pattern: #"\bgh\s+release\s+create\b"#),
        Rule(label: "terraform apply or destroy", pattern: #"\bterraform\s+(apply|destroy)\b"#),
        Rule(label: "kubectl delete", pattern: #"\bkubectl\s+delete\b"#),
    ]

    static let startupFiles: Set<String> = [
        ".bashrc", ".bash_profile", ".bash_login", ".profile", ".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout",
        ".cshrc", ".tcshrc", ".kshrc",
    ]

    /// Path rules for a written file.
    static func path(rule path: String, _ folder: String?) -> String? {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        if let folder, path.hasPrefix("/"), path != folder, !path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") {
            return "a path outside the project folder"
        }
        if matches(path, #"(^|/)\.(ssh|aws|config)(/|$)"#, caseless: false) { return "a path under ~/.ssh, ~/.aws or ~/.config" }
        if matches(name, #"^\.env(\..+)?$"#, caseless: false) { return "a .env file" }
        return startupFiles.contains(name) ? "a shell startup file" : nil
    }
}
