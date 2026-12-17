// HaloKit/Intent.swift
import Foundation

public enum Intent: Codable, Sendable, Equatable {  // what a person asks for, from any surface
    case decide(PermissionID, Decision)         // .allow(confirmed:), .allowAlways, .deny(message:stop:), .pass
    case send(NodeID, text: String, mentions: [NodeID])
    case start(ProjectID, prompt: String, name: String?)
    case resume(NodeID, prompt: String?)
    case interrupt(NodeID)
    case focusTerminal(NodeID)
    case rename(NodeID, String)
    case mute(MuteTarget, Bool)                 // a node or a project
    case set(Setting)
    case hide(MuteTarget, Bool)                 // a node or a project leaves every surface. Hiding it again keeps it hidden for good
    case end(NodeID)                            // stop one session and the processes it started
    case park                                   // end every live session and remember them
    case resumeParked([NodeID])                 // resume these parked sessions and forget the rest
}

public enum Command: Codable, Sendable, Equatable {  // what the core asks a provider to do
    case decide(PermissionID, Decision)
    case deliver(NodeID, text: String)
    case start(ProjectID, prompt: String, name: String?)
    case resume(NodeID, prompt: String?)
    case interrupt(NodeID)
    case ownNotifications(Bool)
    case end(NodeID, [ProcessMark])             // to provider "system": stop the session's process and the ones it started
}

public enum CommandResult: Codable, Sendable, Equatable { case done, held, refused(String), unsupported }

public enum Effect: Sendable, Equatable {       // what the reducer asks the runtime to do
    case persist(Event)
    case publish(WorldPatch)
    case notify(Notice)
    case retract(NoticeID)
    case command(ProviderID, Command)
    case focus(TerminalRef)
    case startTimer(TimerID, Duration)          // it returns as .timer(TimerID)
    case cancelTimer(TimerID)
}

// `reduce(_:_:)` is declared in Reducer.swift, because Swift has no bodiless function declaration.

// MARK: - Types the intents name

/// A surface that sends intents: "window", "menubar", "notification", "cli".
public struct SurfaceID: Hashable, Codable, Sendable, RawName { public let raw: String; public init(raw: String) { self.raw = raw } }

/// The answer to a permission request.
public enum Decision: Codable, Sendable, Hashable {
    case allow(confirmed: Bool)                 // confirmed: a click or ⌥⌘↩, not ⌘↩
    case allowAlways
    case deny(message: String?, stop: Bool)     // stop also interrupts the turn
    case pass                                   // the agent shows its own dialog
}

public enum MuteTarget: Codable, Sendable, Hashable {
    case node(NodeID)
    case project(ProjectID)
}

/// A process to stop: its PID, and when the World last saw its node change. A process that started later
/// took the PID after the one Halo knew, so it is never signalled.
public struct ProcessMark: Codable, Sendable, Hashable {
    public var pid: Int32
    public var seen: Date
    public var isAgent: Bool                    // the agent's own process. It takes an interrupt (M0 fact 9)

    public init(pid: Int32, seen: Date, isAgent: Bool = false) {
        self.pid = pid
        self.seen = seen
        self.isAgent = isAgent
    }
}

/// One value of the settings table, such as "notifications.owner" = "halo".
public struct Setting: Codable, Sendable, Hashable {
    public var key: String
    public var value: SettingValue
    public init(key: String, value: SettingValue) {
        self.key = key
        self.value = value
    }
}

public enum SettingValue: Codable, Sendable, Hashable {
    case bool(Bool)
    case number(Double)
    case text(String)
}

public struct NoticeID: Hashable, Codable, Sendable, RawName { public let raw: String; public init(raw: String) { self.raw = raw } }

public enum NoticeKind: String, Codable, Sendable, CaseIterable {
    case needsYou, turnFinished, error, usage, deliveryFailed, processFailed
}

/// A button on a notification. A click on the notice itself is `open`.
public enum NoticeChoice: String, Codable, Sendable, CaseIterable { case open, allow, deny }

/// A native notification.
public struct Notice: Identifiable, Codable, Sendable, Equatable {
    public let id: NoticeID
    public var kind: NoticeKind
    public var title: String                    // the session name
    public var body: String                     // one line
    public var node: NodeID?
    public var permission: PermissionID?        // set when the notice answers a permission
    public var choices: [NoticeChoice]          // the buttons. A risky request gets open and deny only

    public init(id: NoticeID, kind: NoticeKind, title: String, body: String, node: NodeID? = nil, permission: PermissionID? = nil, choices: [NoticeChoice] = []) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.node = node
        self.permission = permission
        self.choices = choices
    }
}

/// The terminal tab a session runs in, as one TerminalBridge found it.
public struct TerminalRef: Codable, Sendable, Hashable {
    public var bridge: String                   // TerminalBridge.id, such as "apple-terminal"
    public var tty: String?
    public var handle: String?                  // the bridge's own window and tab reference

    public init(bridge: String, tty: String? = nil, handle: String? = nil) {
        self.bridge = bridge
        self.tty = tty
        self.handle = handle
    }
}

/// What changed in the World with one event. Surfaces apply it to their copy.
public struct WorldPatch: Codable, Sendable, Equatable {
    public var at: Date
    public var nodes: [Node] = []                       // added or changed
    public var edges: [Edge] = []
    public var permissions: [Permission] = []
    public var removedNodes: [NodeID] = []
    public var removedEdges: [EdgeID] = []
    public var removedPermissions: [PermissionID] = []
    public var usage: [UsageWindow]? = nil              // every window, when one changed
    public var colors: [NodeID: Finish] = [:]
    public var providers: [ProviderID: StatePath] = [:]
    public var notices: [ProviderID: StatePath] = [:]
    public var hints: [PermissionID: String] = [:]      // a passing hint, such as: this command needs a click
    public var core: StatePath? = nil                   // chart 10, when it changed
    public var setup: [String: StatePath] = [:]         // chart 13 states that changed
    public var setupReasons: [String: String] = [:]     // setup failure reasons that changed
    public var sends: [ChatSend] = []                   // chart 11 messages added or changed
    public var removedSends: [EventID] = []
    public var settings: [String: SettingValue] = [:]   // settings that changed
    public var muted: Set<MuteTarget>? = nil            // every muted node and project, when the set changed
    public var hidden: [MuteTarget: StatePath]? = nil   // chart 14, every hidden node and project, when one changed
    public var parked: [NodeID: StatePath]? = nil       // chart 15, every parked session, when one changed

    public init(at: Date) { self.at = at }
}

extension WorldPatch {
    /// A missing key takes its default, so a patch from an older build still decodes.
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        self.init(at: try keys.decode(Date.self, forKey: .at))
        nodes = try keys.value(.nodes, or: [])
        edges = try keys.value(.edges, or: [])
        permissions = try keys.value(.permissions, or: [])
        removedNodes = try keys.value(.removedNodes, or: [])
        removedEdges = try keys.value(.removedEdges, or: [])
        removedPermissions = try keys.value(.removedPermissions, or: [])
        usage = try keys.optional(.usage)
        colors = try keys.value(.colors, or: [:])
        providers = try keys.value(.providers, or: [:])
        notices = try keys.value(.notices, or: [:])
        hints = try keys.value(.hints, or: [:])
        core = try keys.optional(.core)
        setup = try keys.value(.setup, or: [:])
        setupReasons = try keys.value(.setupReasons, or: [:])
        sends = try keys.value(.sends, or: [])
        removedSends = try keys.value(.removedSends, or: [])
        settings = try keys.value(.settings, or: [:])
        muted = try keys.optional(.muted)
        hidden = try keys.optional(.hidden)
        parked = try keys.optional(.parked)
    }
}
