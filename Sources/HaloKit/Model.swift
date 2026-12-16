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

    public init(id: PermissionID, node: NodeID, call: ToolCall, risk: Risk, state: StatePath, since: Date) {
        self.id = id
        self.node = node
        self.call = call
        self.risk = risk
        self.state = state
        self.since = since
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

    public init(name: String, used: Double?, resetsAt: Date?, length: TimeInterval? = nil, readAt: Date? = nil, state: StatePath = "") {
        self.name = name
        self.used = used
        self.resetsAt = resetsAt
        self.length = length
        self.readAt = readAt
        self.state = state
    }
}
