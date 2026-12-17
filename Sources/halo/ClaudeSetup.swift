import Foundation
import HaloKit

typealias Fields = [String: JSONValue]

/// Where Halo's hook entries point: the hook server's port and the token in every URL.
struct HookAddress: Sendable, Equatable {
    var port: UInt16
    var token: String
}

/// config.json in Halo's data folder: the hook address, and what setup saved before it changed settings.json.
struct HaloConfig: Sendable, Equatable {
    var address: HookAddress?
    var savedStatusLine: JSONValue?          // the statusLine value before the tap. Absent or null: there was none
    var savedNotifications: Fields?          // the notification keys before Halo took them. An absent key was absent
    var retired: [String] = []               // the tokens a New token replaced. Their entries may still be in settings.json

    static func read(_ url: URL) -> HaloConfig {
        let fields = JSONFile.read(url).fields
        return HaloConfig(
            address: address(fields),
            savedStatusLine: fields["statusLine"],
            savedNotifications: fields["notifications"]?.object,
            retired: fields["retired"]?.array?.compactMap(\.string) ?? []
        )
    }

    /// Every token whose hook entries are Halo's: the current one and the retired ones. An empty token matches
    /// every hook URL, so it never counts.
    var tokens: [String] {
        ([address?.token].compactMap { $0 } + retired).filter { !$0.isEmpty }
    }

    private static func address(_ fields: Fields) -> HookAddress? {
        guard case .number(let port)? = fields["port"], let value = UInt16(exactly: port),
              let token = fields["token"]?.string, !token.isEmpty else { return nil }
        return HookAddress(port: value, token: token)
    }
}

/// The three setup steps of Claude Code (§ Setup steps, with decisions 9.1 and 9.7), as they show in settings.json.
/// The import rule gives the halo command HaloKit and Foundation only, so it keeps its own copy of what
/// HaloClaudeCode writes. Fixtures/2f/settings-applied.json is the provider's own output.
enum ClaudeSetup {
    static let provider = ProviderID(raw: "claude-code")
    static let steps = ["hooks", "statusLine", "notifications"]

    /// The setting that holds the person's switch of a step (chart 13).
    static func switchKey(_ step: String) -> String { Setup.key(provider, step) }

    // MARK: - Hooks

    /// Every event that gets the post command. SessionStart gets only the launch command.
    static let events = [
        "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionDenied",
        "Notification", "Stop", "StopFailure", "Interrupt", "SubagentStart", "SubagentStop", "TeammateIdle",
        "TaskCreated", "TaskCompleted", "PreCompact", "PostCompact", "CwdChanged",
    ]

    /// The one entry Halo puts under each event: a curl command that posts the hook to Halo, and that ends with
    /// success while Halo is closed. Claude Code gives each command 5 s on top of curl's own limit.
    static func entries(_ address: HookAddress) -> Fields {
        let url = "http://127.0.0.1:\(address.port)/h/\(address.token)"
        let entry = { (command: String, limit: Double) in
            JSONValue.object(["type": .string("command"), "command": .string(command), "timeout": .number(limit + 5)])
        }
        let post = entry("curl -s -m 2 -o /dev/null -H 'Expect:' --data-binary @- \"\(url)\" || true", 2)
        var entries = Dictionary(uniqueKeysWithValues: events.map { ($0, post) })
        entries["PermissionRequest"] = entry("curl -sf -m 600 -H 'Expect:' --data-binary @- \"\(url)\" || true", 600)
        entries["SessionStart"] = .object([
            "type": .string("command"), "async": .bool(true), "command": .string(startCommand(address)),
        ])
        return entries
    }

    static func startCommand(_ address: HookAddress) -> String {
        "curl -s -m 1 --data-binary @- \"http://127.0.0.1:\(address.port)/s/\(address.token)"
            + "?pid=$PPID&sock=$CLAUDE_CODE_MESSAGING_SOCKET&tok=$CLAUDE_CODE_MESSAGING_TOKEN\" || true"
    }

    /// The events whose Halo entry is not in the settings, sorted.
    static func missingEvents(in settings: Fields, _ address: HookAddress) -> [String] {
        entries(address).filter { event, entry in !hooks(settings, event).contains(entry) }.keys.sorted()
    }

    /// Every entry under an event, across its matcher groups.
    static func hooks(_ settings: Fields, _ event: String) -> [JSONValue] {
        settings["hooks"]?[event]?.array?.flatMap { $0["hooks"]?.array ?? [] } ?? []
    }

    /// An entry is Halo's when its URL or command carries Halo's token.
    static func isHalo(_ entry: JSONValue, token: String) -> Bool {
        let target = entry["url"]?.string ?? entry["command"]?.string ?? ""
        return target.contains("/h/\(token)") || target.contains("/s/\(token)")
    }

    /// The other ports that Halo's own entries name, sorted: an older build wrote them, and Halo moves them
    /// to its port at its next launch.
    static func formerPorts(in settings: Fields, _ address: HookAddress) -> [UInt16] {
        let own = (events + ["PermissionRequest", "SessionStart"]).flatMap { hooks(settings, $0) }
            .filter { isHalo($0, token: address.token) }
        let ports = own.compactMap { port(of: $0["url"]?.string ?? $0["command"]?.string ?? "") }
        return Set(ports).subtracting([address.port]).sorted()
    }

    /// True when one of Halo's own entries is not as this build writes it: an older build wrote it, as an HTTP
    /// hook, and Halo writes it again at its next launch.
    static func hasFormerEntries(in settings: Fields, _ address: HookAddress) -> Bool {
        entries(address).contains { event, wanted in
            hooks(settings, event).contains { isHalo($0, token: address.token) && $0 != wanted }
        }
    }

    /// The port of the first http://127.0.0.1:<port>/ address in a hook URL or command.
    static func port(of target: String) -> UInt16? {
        guard let host = target.range(of: "://127.0.0.1:") else { return nil }
        return UInt16(target[host.upperBound...].prefix(while: \.isNumber))
    }

    /// The settings without the entries of any of the tokens.
    static func removingHooks(from settings: Fields, tokens: [String]) -> Fields {
        tokens.reduce(settings) { removingHooks(from: $0, token: $1) }
    }

    /// The settings without Halo's entries. A group or an event left empty goes too. Nothing else changes.
    static func removingHooks(from settings: Fields, token: String) -> Fields {
        guard let hooks = settings["hooks"]?.object else { return settings }
        var result = settings
        let kept = hooks.compactMapValues { groups in strip(groups, token: token) }
        result["hooks"] = kept.isEmpty ? nil : .object(kept)
        return result
    }

    private static func strip(_ groups: JSONValue, token: String) -> JSONValue? {
        guard let list = groups.array else { return groups }
        let kept = list.compactMap { group -> JSONValue? in
            guard var fields = group.object, let entries = fields["hooks"]?.array else { return group }
            let others = entries.filter { !isHalo($0, token: token) }
            guard !others.isEmpty else { return nil }
            fields["hooks"] = .array(others)
            return .object(fields)
        }
        return kept.isEmpty ? nil : .array(kept)
    }

    // MARK: - Status line tap

    /// True when the statusLine command runs `halo statusline`, by any path to the halo command, with or without
    /// flags: the bare `halo statusline` of older setups, or the quoted helper path with `--data` that setup writes now.
    static func isTap(_ statusLine: JSONValue?) -> Bool {
        let words = ShellWords.split(statusLine?["command"]?.string ?? "")
        guard let program = words.first else { return false }
        return URL(filePath: program).lastPathComponent == "halo" && words.dropFirst().contains("statusline")
    }

    /// The saved command line, from a saved statusLine object or a saved command string.
    static func command(of saved: JSONValue?) -> String? {
        let text = saved?.string ?? saved?["command"]?.string
        return text?.isEmpty == false ? text : nil
    }

    /// The settings with the person's own statusLine back in place of the tap. With none saved, the key goes.
    static func removingTap(from settings: Fields, saved: JSONValue?) -> Fields {
        guard isTap(settings["statusLine"]) else { return settings }
        var result = settings
        result["statusLine"] = command(of: saved) == nil ? nil : restorable(saved)
        return result
    }

    private static func restorable(_ saved: JSONValue?) -> JSONValue? {
        guard let text = saved?.string else { return saved }
        return .object(["type": .string("command"), "command": .string(text)])
    }

    // MARK: - Notifications

    static let notificationKeys = ["preferredNotifChannel", "inputNeededNotifEnabled", "agentPushNotifEnabled"]

    /// True while Claude Code's own notifications are off, as `ownNotifications(true)` leaves them.
    static func notificationsOwned(_ settings: Fields) -> Bool {
        settings["preferredNotifChannel"]?.string == "notifications_disabled"
    }

    /// The settings with the saved notification keys back. A key that was absent goes.
    static func restoringNotifications(in settings: Fields, saved: Fields?) -> Fields {
        guard let saved, notificationsOwned(settings) else { return settings }
        var result = settings
        for key in notificationKeys { result[key] = saved[key] }
        return result
    }

    /// The settings with all three steps reverted.
    static func reverted(_ settings: Fields, _ config: HaloConfig) -> Fields {
        let unhooked = removingHooks(from: settings, tokens: config.tokens)
        let untapped = removingTap(from: unhooked, saved: config.savedStatusLine)
        return restoringNotifications(in: untapped, saved: config.savedNotifications)
    }
}

/// Splits a command line into words as sh does for plain words: blanks separate, quotes group, a backslash escapes.
/// HaloClaudeCode keeps the same reader for the step it writes.
struct ShellWords {
    private var words: [String] = []
    private var word: String?
    private var quote: Character?
    private var escaped = false

    static func split(_ line: String) -> [String] {
        var reader = ShellWords()
        line.forEach { reader.take($0) }
        reader.close()
        return reader.words
    }

    private mutating func take(_ character: Character) {
        if escaped {
            escaped = false
            return append(character)
        }
        switch (quote, character) {
        case (nil, " "), (nil, "\t"): close()
        case (nil, "\""), (nil, "'"): open(character)
        case (.some(let mark), _) where character == mark: quote = nil
        case (.some("'"), _): append(character)
        case (_, "\\"): escaped = true
        default: append(character)
        }
    }

    private mutating func open(_ mark: Character) {
        quote = mark
        word = word ?? ""
    }

    private mutating func append(_ character: Character) {
        word = (word ?? "") + String(character)
    }

    private mutating func close() {
        if let word { words.append(word) }
        word = nil
    }
}
