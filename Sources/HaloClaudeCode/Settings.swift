import Foundation
import HaloKit

/// Halo's hook entries in ~/.claude/settings.json (§ Setup steps, with decision 9.1).
enum HookEntries {
    static let stepID = "hooks"

    /// Every event that gets the HTTP entry with a 2 s timeout. SessionStart gets only the command entry.
    static let httpEvents = [
        "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionDenied",
        "Notification", "Stop", "StopFailure", "Interrupt", "SubagentStart", "SubagentStop", "TeammateIdle",
        "TaskCreated", "TaskCompleted", "PreCompact", "PostCompact", "CwdChanged",
    ]

    static func url(port: UInt16, token: String) -> String {
        "http://127.0.0.1:\(port)/h/\(token)"
    }

    static func command(port: UInt16, token: String) -> String {
        "curl -s -m 1 --data-binary @- \"http://127.0.0.1:\(port)/s/\(token)"
            + "?pid=$PPID&sock=$CLAUDE_CODE_MESSAGING_SOCKET&tok=$CLAUDE_CODE_MESSAGING_TOKEN\" || true"
    }

    static func http(port: UInt16, token: String, timeout: Double) -> JSONValue {
        .object(["type": .string("http"), "url": .string(url(port: port, token: token)), "timeout": .number(timeout)])
    }

    /// The hooks block, one matcher group per event. No entry sets onFailure, so a failed hook lets Claude Code go on.
    static func block(port: UInt16, token: String) -> [String: JSONValue] {
        let group = { (entry: JSONValue) in JSONValue.array([.object(["hooks": .array([entry])])]) }
        var block = Dictionary(uniqueKeysWithValues: httpEvents.map { ($0, group(http(port: port, token: token, timeout: 2))) })
        block["PermissionRequest"] = group(http(port: port, token: token, timeout: 600))
        let start = JSONValue.object([
            "type": .string("command"), "async": .bool(true), "command": .string(command(port: port, token: token)),
        ])
        block["SessionStart"] = group(start)
        return block
    }

    /// An entry is Halo's when its URL or command carries Halo's token.
    static func isHalo(_ entry: JSONValue, token: String) -> Bool {
        let target = entry.text("url") ?? entry.text("command") ?? ""
        return target.contains("/h/\(token)") || target.contains("/s/\(token)")
    }

    /// The settings with Halo's entries removed, and nothing else changed.
    static func removed(from settings: JSONValue, token: String) -> JSONValue {
        guard var fields = settings.object, let hooks = fields["hooks"]?.object else { return settings }
        let kept = hooks.compactMapValues { groups in strip(groups, token: token) }
        fields["hooks"] = kept.isEmpty ? nil : .object(kept)
        return .object(fields)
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

    /// The settings with Halo's entries for this port, after any older Halo entries.
    static func merged(into settings: JSONValue, port: UInt16, token: String) -> JSONValue {
        var fields = removed(from: settings, token: token).object ?? [:]
        var hooks = fields["hooks"]?.object ?? [:]
        for (event, groups) in block(port: port, token: token) {
            hooks[event] = .array((hooks[event]?.array ?? []) + (groups.array ?? []))
        }
        fields["hooks"] = .object(hooks)
        return .object(fields)
    }

    /// True when every entry of the block is in the settings, with this port.
    static func installed(in settings: JSONValue, port: UInt16, token: String) -> Bool {
        block(port: port, token: token).allSatisfy { event, groups in
            let wanted = groups.array?.first?["hooks"]?.array?.first
            let present = settings["hooks"]?[event]?.array?.flatMap { $0["hooks"]?.array ?? [] } ?? []
            return wanted.map(present.contains) ?? false
        }
    }

    static func step(port: UInt16, token: String) -> SetupStep {
        let change = JSONValue.object(["hooks": .object(block(port: port, token: token))])
        return SetupStep(
            id: stepID, title: "Claude Code hooks",
            change: "Add to ~/.claude/settings.json:\n" + SettingsFile.text(change)
        )
    }
}

/// Reads and writes a settings file as JSON. A missing or broken file reads as an empty object.
enum SettingsFile {
    static func read(_ url: URL) -> JSONValue {
        guard let data = try? Data(contentsOf: url), let value = JSONValue.parse(data), value.object != nil else {
            return .object([:])
        }
        return value
    }

    static func text(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Writes the file in one step and keeps its file mode.
    static func write(_ value: JSONValue, to url: URL) throws {
        let manager = FileManager.default
        let mode = (try? manager.attributesOfItem(atPath: url.path))?[.posixPermissions]
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((text(value) + "\n").utf8).write(to: url, options: .atomic)
        if let mode { try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
    }
}

/// The provider link (§ Capabilities and link state). Chart 9 owns what follows from it.
enum LinkState: String, Sendable {
    case absent, hookless, hooked

    var capabilities: Capabilities {
        switch self {
        case .absent: []
        case .hookless: [.start, .resume, .subagents, .cost]
        // Decision 9.3: one SIGINT ends the session, so interrupt is not offered.
        case .hooked: [.permissions, .chat, .start, .resume, .subagents, .usageWindows, .cost, .tasks, .notifications]
        }
    }
}

/// Where Halo's hook entries point: the port and the token of the hook server.
struct HookAddress: Sendable, Equatable {
    let port: UInt16
    let token: String
}

/// What the link state is computed from.
struct LinkFacts: Sendable, Equatable {
    var installed = false        // a claude command or a ~/.claude folder exists
    var hooksPresent = false     // Halo's entries are in settings.json with the current port
    var policyBlocks = false     // a managed policy, or the person, turned user hooks off
    var serverBound = false
    var notifies = true          // Claude Code sends its own notifications (decision 9.7)

    var link: LinkState {
        guard installed else { return .absent }
        return hooksPresent && !policyBlocks && serverBound ? .hooked : .hookless
    }

    static func read(_ paths: ClaudePaths, _ address: HookAddress, bound: Bool) -> LinkFacts {
        let settings = SettingsFile.read(paths.settingsFile)
        let managed = SettingsFile.read(paths.managedSettingsFile)
        let folder = FileManager.default.fileExists(atPath: paths.claudeFolder.path)
        return LinkFacts(
            installed: folder || paths.binary != nil,
            hooksPresent: HookEntries.installed(in: settings, port: address.port, token: address.token),
            policyBlocks: managed["allowManagedHooksOnly"]?.bool == true || settings["disableAllHooks"]?.bool == true,
            serverBound: bound,
            notifies: settings["preferredNotifChannel"]?.string != "notifications_disabled"
        )
    }
}
