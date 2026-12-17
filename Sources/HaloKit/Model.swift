// HaloKit/Model.swift
import Foundation

public struct ProviderID: Hashable, Codable, Sendable, RawName { public let raw: String; public init(raw: String) { self.raw = raw } }  // "claude-code"
public struct NodeID: Hashable, Codable, Sendable, RawName { public let raw: String; public init(raw: String) { self.raw = raw } }      // "claude-code/session/5f2c…", opaque to all code
public struct ProjectID: Hashable, Codable, Sendable, RawName { public let raw: String; public init(raw: String) { self.raw = raw } }   // the project folder
public typealias StatePath = String                                                                                                     // "live.working.tool"

public enum NodeKind: String, Codable, Sendable, CaseIterable {
    case session, subagent, teammate   // agents. All three run the Session chart
    case process                       // a command an agent started. Listening is a state, not a kind
    case connection                    // a tool server an agent calls, such as an MCP server
    case artifact                      // a file an agent wrote
}

public struct Node: Identifiable, Codable, Sendable, Equatable {
    public let id: NodeID
    public let kind: NodeKind
    public let provider: ProviderID
    public var owner: NodeID?          // nil for sessions
    public var project: ProjectID
    public var name: String            // written by Namer, or set by the person
    public var state: StatePath        // where its statechart stands
    public var since: Date             // when it entered that state. Wait time is World.at - since
    public var flags: Set<Flag>        // .error, .compacting
    public var facts: Facts
    public var hints = NameHints()     // what the Namer names it from. Later events add hints
    public var inFlight: [ToolCall] = [] // calls started and not ended. Charts 1 and 4 count them. Chart 5 reads the one that ends
    public var turnStart: Date?        // when the current turn began. Chart 1 notifies after a turn of 30 s or more

    public init(
        id: NodeID, kind: NodeKind, provider: ProviderID, owner: NodeID? = nil, project: ProjectID,
        name: String, state: StatePath, since: Date, flags: Set<Flag> = [], facts: Facts = Facts()
    ) {
        self.id = id
        self.kind = kind
        self.provider = provider
        self.owner = owner
        self.project = project
        self.name = name
        self.state = state
        self.since = since
        self.flags = flags
        self.facts = facts
    }
}

/// Readings. Every field is optional. An absent reading is not drawn.
public struct Facts: Codable, Sendable, Equatable {
    public var model: String?
    public var folder: String?
    public var branch: String?
    public var review: Review?         // pull request number and its check state
    public var tokens: TokenCount?     // input, output, cacheRead, cacheWrite
    public var context: Double?        // 0...1 of the context window
    public var cost: Decimal?          // US dollars
    public var tasks: TaskProgress?    // done, total
    public var lines: LineChange?      // added, removed
    public var tool: ToolCall?         // the call in flight
    public var wake: Wake?             // next run of a looping session: at, every
    public var pid: Int32?
    public var ports: [UInt16] = []
    public var exit: Int32?            // processes
    public var path: String?           // artifacts
    public var calls: Int = 0          // connections
    public var terminal: TerminalRef?  // the terminal tab the session runs in. focusTerminal brings it to the front
    public var costIsEstimate = false  // `cost` adds estimates. Captions draw ≈. A real cost clears it (C-2)
    public var transcript: String?     // the transcript path (C-2)

    public init() {}
}

public enum EdgeKind: String, Codable, Sendable { case owns, uses, talks, becomes }

public struct Edge: Identifiable, Codable, Sendable, Equatable {
    public let id: EdgeID              // from, to and kind
    public let from: NodeID
    public let to: NodeID
    public let kind: EdgeKind
    public var volume: Int             // events on this edge in the last hour. Drives line weight
    public var last: Date
    public var state: StatePath        // talks edges run the Message chart. Others stay "steady"
    public var note: String?           // last message summary, or "resumed", "fork", "cleared"
    public var hash: String?           // the message in flight. Chart 6 delivers it on a messageReceived with this hash
    public var beats: [Date] = []      // the times of the newest 64 events within the hour. volume is their count

    public init(from: NodeID, to: NodeID, kind: EdgeKind, last: Date, state: StatePath = "steady") {
        self.id = EdgeID(from: from, to: to, kind: kind)
        self.from = from
        self.to = to
        self.kind = kind
        self.volume = 0
        self.last = last
        self.state = state
        self.note = nil
    }
}

public struct World: Codable, Sendable, Equatable {
    public var at: Date                              // time of the last event applied
    public var nodes: [NodeID: Node] = [:]
    public var edges: [EdgeID: Edge] = [:]
    public var permissions: [PermissionID: Permission] = [:]
    public var usage: [UsageWindow] = []             // plan windows, newest reading of each
    public var colors: [NodeID: Finish] = [:]        // from Palette.assign
    public var providers: [ProviderID: StatePath] = [:]
    public var notices: [ProviderID: StatePath] = [:] // who owns notifications, per provider
    public var core: StatePath = ""                  // chart 10
    public var setup: [String: StatePath] = [:]      // chart 13, keyed "<provider>/<step id>"
    public var setupReasons: [String: String] = [:]  // why a setup step failed, by the same key
    public var sends: [EventID: ChatSend] = [:]      // chart 11, one per composer message
    public var settings: [String: SettingValue] = [:] // the values of the settings table that charts read
    public var muted: Set<MuteTarget> = []           // nodes and projects with no notice
    public var hidden: [MuteTarget: StatePath] = [:] // chart 14: nodes and projects on no surface. Read it with isHidden(_:)
    public var parked: [NodeID: StatePath] = [:]     // chart 15: sessions Halo ended, or that died while Halo was off
    public var paths: [String: Set<NodeID>] = [:]    // files that are not artifacts yet, with the agents that touched them (chart 5)

    public init(at: Date) { self.at = at }
}

// MARK: - Types the model names

/// An opaque name. It codes as one JSON string, also as a dictionary key, so a World reads as plain JSON.
public protocol RawName: Hashable, Codable, Sendable, CodingKeyRepresentable, CustomStringConvertible {
    var raw: String { get }
    init(raw: String)
}

extension RawName {
    public init(_ raw: String) { self.init(raw: raw) }
    public var description: String { raw }

    public init(from decoder: any Decoder) throws {
        self.init(raw: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }

    public var codingKey: any CodingKey { NameKey(stringValue: raw) }
    public init?<T: CodingKey>(codingKey: T) { self.init(raw: codingKey.stringValue) }
}

struct NameKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// One edge per pair of nodes and kind.
public struct EdgeID: Hashable, Codable, Sendable, RawName {
    public let raw: String
    public init(raw: String) { self.raw = raw }
    public init(from: NodeID, to: NodeID, kind: EdgeKind) { self.raw = "\(from.raw) \(kind.rawValue) \(to.raw)" }
}

public struct PermissionID: Hashable, Codable, Sendable, RawName { public let raw: String; public init(raw: String) { self.raw = raw } }

public enum Flag: String, Codable, Sendable, CaseIterable { case error, compacting }

/// A pull request of the session's branch.
public struct Review: Codable, Sendable, Hashable {
    public enum Checks: String, Codable, Sendable { case passed, failed, pending, none }
    public var number: Int
    public var checks: Checks
    public init(number: Int, checks: Checks) {
        self.number = number
        self.checks = checks
    }
}

public struct TokenCount: Codable, Sendable, Hashable {
    public var input: Int
    public var output: Int
    public var cacheRead: Int
    public var cacheWrite: Int
    public init(input: Int, output: Int, cacheRead: Int = 0, cacheWrite: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }
}

/// Tasks done of the session's task list. `Progress` is a Foundation class, so this type takes another name.
public struct TaskProgress: Codable, Sendable, Hashable {
    public var done: Int
    public var total: Int
    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

public struct LineChange: Codable, Sendable, Hashable {
    public var added: Int
    public var removed: Int
    public init(added: Int, removed: Int) {
        self.added = added
        self.removed = removed
    }
}

/// The next run of a looping session.
public struct Wake: Codable, Sendable, Hashable {
    public var at: Date
    public var every: TimeInterval?    // seconds between runs, when the loop has a fixed period
    public init(at: Date, every: TimeInterval? = nil) {
        self.at = at
        self.every = every
    }
}

/// The five finishes of the design system. `Palette.assign` gives one to every session and teammate.
public enum Finish: String, Codable, Sendable, CaseIterable { case sierra, alpine, lavender, blush, glacier }

/// How dangerous a requested tool call is. `Risk.classify` returns it.
public enum Risk: Codable, Sendable, Hashable {
    case low
    case high(rule: String)            // the rule that matched, shown on the card
}

/// A held permission request. The Permission chart runs on it.
public struct Permission: Identifiable, Codable, Sendable, Equatable {
    public let id: PermissionID
    public var node: NodeID            // the agent that asks
    public var call: ToolCall
    public var risk: Risk
    public var state: StatePath
    public var since: Date
    public var input: String?          // the compact tool input, for the inspector card (C-2)

    public init(id: PermissionID, node: NodeID, call: ToolCall, risk: Risk, state: StatePath, since: Date, input: String? = nil) {
        self.id = id
        self.node = node
        self.call = call
        self.risk = risk
        self.state = state
        self.since = since
        self.input = input
    }
}

/// A plan window, such as "session" (5 hours), "week" (7 days) or "spend". The Usage window chart runs on it.
public struct UsageWindow: Codable, Sendable, Equatable {
    public var name: String
    public var used: Double?           // 0...1. nil while unknown
    public var resetsAt: Date?
    public var length: TimeInterval?   // seconds. nil for a window with no length, such as spend
    public var readAt: Date?           // when the provider read it
    public var state: StatePath
    public var notified: Set<StatePath> = [] // levels notified in the current period. Chart 7 notifies each once

    public init(name: String, used: Double?, resetsAt: Date?, length: TimeInterval? = nil, readAt: Date? = nil, state: StatePath = "") {
        self.name = name
        self.used = used
        self.resetsAt = resetsAt
        self.length = length
        self.readAt = readAt
        self.state = state
    }
}

/// A message sent from the composer. The Chat send chart runs on it.
public struct ChatSend: Identifiable, Codable, Sendable, Equatable {
    public let id: EventID             // the intent event that sent it
    public var node: NodeID
    public var hash: String            // SHA-1 of the text. The turnStarted that carries it delivers a held send
    public var state: StatePath
    public var since: Date
    public var reason: String?         // why it was refused

    public init(id: EventID, node: NodeID, hash: String, state: StatePath, since: Date) {
        self.id = id
        self.node = node
        self.hash = hash
        self.state = state
        self.since = since
    }
}

// MARK: - Tolerant decoding
// A missing key takes its default, so a snapshot or a fixture written before a field existed still decodes.
// Unknown keys are ignored.

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, or fallback: @autoclosure () -> T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback()
    }

    func optional<T: Decodable>(_ key: Key) throws -> T? {
        try decodeIfPresent(T.self, forKey: key)
    }
}

extension Node {
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        id = try keys.decode(NodeID.self, forKey: .id)
        kind = try keys.decode(NodeKind.self, forKey: .kind)
        provider = try keys.decode(ProviderID.self, forKey: .provider)
        owner = try keys.optional(.owner)
        project = try keys.value(.project, or: ProjectID(""))
        name = try keys.value(.name, or: "")
        state = try keys.value(.state, or: "")
        since = try keys.value(.since, or: .distantPast)
        flags = try keys.value(.flags, or: [])
        facts = try keys.value(.facts, or: Facts())
        hints = try keys.value(.hints, or: NameHints())
        inFlight = try keys.value(.inFlight, or: [])
        turnStart = try keys.optional(.turnStart)
    }
}

extension Facts {
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        model = try keys.optional(.model)
        folder = try keys.optional(.folder)
        branch = try keys.optional(.branch)
        review = try keys.optional(.review)
        tokens = try keys.optional(.tokens)
        context = try keys.optional(.context)
        cost = try keys.optional(.cost)
        tasks = try keys.optional(.tasks)
        lines = try keys.optional(.lines)
        tool = try keys.optional(.tool)
        wake = try keys.optional(.wake)
        pid = try keys.optional(.pid)
        ports = try keys.value(.ports, or: [])
        exit = try keys.optional(.exit)
        path = try keys.optional(.path)
        calls = try keys.value(.calls, or: 0)
        terminal = try keys.optional(.terminal)
        costIsEstimate = try keys.value(.costIsEstimate, or: false)
        transcript = try keys.optional(.transcript)
    }
}

extension Edge {
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        from = try keys.decode(NodeID.self, forKey: .from)
        to = try keys.decode(NodeID.self, forKey: .to)
        kind = try keys.decode(EdgeKind.self, forKey: .kind)
        id = try keys.value(.id, or: EdgeID(from: from, to: to, kind: kind))
        volume = try keys.value(.volume, or: 0)
        last = try keys.value(.last, or: .distantPast)
        state = try keys.value(.state, or: "steady")
        note = try keys.optional(.note)
        hash = try keys.optional(.hash)
        beats = try keys.value(.beats, or: [])
    }
}

extension World {
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        self.init(at: try keys.value(.at, or: .distantPast))
        nodes = try keys.value(.nodes, or: [:])
        edges = try keys.value(.edges, or: [:])
        permissions = try keys.value(.permissions, or: [:])
        usage = try keys.value(.usage, or: [])
        colors = try keys.value(.colors, or: [:])
        providers = try keys.value(.providers, or: [:])
        notices = try keys.value(.notices, or: [:])
        core = try keys.value(.core, or: "")
        setup = try keys.value(.setup, or: [:])
        setupReasons = try keys.value(.setupReasons, or: [:])
        sends = try keys.value(.sends, or: [:])
        settings = try keys.value(.settings, or: [:])
        muted = try keys.value(.muted, or: [])
        hidden = try keys.value(.hidden, or: [:])
        parked = try keys.value(.parked, or: [:])
        paths = try keys.value(.paths, or: [:])
    }
}

extension UsageWindow {
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        name = try keys.decode(String.self, forKey: .name)
        used = try keys.optional(.used)
        resetsAt = try keys.optional(.resetsAt)
        length = try keys.optional(.length)
        readAt = try keys.optional(.readAt)
        state = try keys.value(.state, or: "")
        notified = try keys.value(.notified, or: [])
    }
}

extension Permission {
    /// A permission with no risk on record decodes as high, so that no habit key allows it.
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        id = try keys.decode(PermissionID.self, forKey: .id)
        node = try keys.decode(NodeID.self, forKey: .node)
        call = try keys.decode(ToolCall.self, forKey: .call)
        risk = try keys.value(.risk, or: .high(rule: "unclassified"))
        state = try keys.value(.state, or: "")
        since = try keys.value(.since, or: .distantPast)
        input = try keys.optional(.input)
    }
}
