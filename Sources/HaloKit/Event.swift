// HaloKit/Event.swift
import Foundation

public struct Event: Codable, Sendable, Equatable {
    public let id: EventID             // dedupe key. The same fact from two sources has the same id
    public let at: Date                // when it happened. The reducer reads no other clock
    public let provider: ProviderID    // "halo" for intents and timers, "system" for the process tracker
    public let subject: NodeID
    public let kind: EventKind

    public init(id: EventID, at: Date, provider: ProviderID, subject: NodeID, kind: EventKind) {
        self.id = id
        self.at = at
        self.provider = provider
        self.subject = subject
        self.kind = kind
    }
}

public enum EventKind: Codable, Sendable, Equatable {
    // Life of a node
    case appeared(NodeSeed)                  // first sight: kind, owner, project, name hints
    case turnStarted(TurnStart)              // a prompt or an inbound message began a turn
    case toolStarted(ToolCall)
    case toolEnded(ToolCallID, ToolOutcome)  // .ok or .failed, with a one-line summary
    case blocked(Blocker)                    // .permission(request), .question, .plan: it needs a person
    case unblocked
    case turnEnded(TurnEnd)                  // .ok, .failed(reason), .interrupted
    case slept(Wake)                         // it will run again at a known time
    case vanished                            // its process is gone. It can be resumed
    case exited(status: Int32)               // processes
    case ended
    // Readings. They change facts, never state
    case measured(Reading)
    // Relations
    case linked(to: NodeID, EdgeKind, note: String?)
    case messageSent(MessageEnd)             // text hash, summary, peer
    case messageReceived(MessageEnd)
    case messageRefused(MessageEnd)
    // Account
    case usageWindow(UsageWindow)            // name, used 0...1, resetsAt
    case providerChanged(StatePath)          // absent, hookless, hooked
    case agentNotifies(Bool)                 // the agent sends its own notifications
    // From Halo itself
    case intent(Intent, from: SurfaceID)
    case timer(TimerID)
    case commandEnded(Command, CommandResult)  // what a provider answered to a command
    case lifecycle(Lifecycle)                // launched, setupApplied, setupFailed, setupListed, loaded, caughtUp, quitRequested, drained
    // Forward compatibility: stored, shown in the debug view, ignored by every chart
    case unknown(name: String, payload: Data)
}

public struct ToolCall: Codable, Sendable, Equatable {
    public var id: ToolCallID
    public var tool: String            // the agent's own tool name, shown as is
    public var verb: ToolVerb          // read, write, run, search, fetch, spawn, message, call, other. Picks the symbol
    public var summary: String         // one line for people: the command, the path, the URL
    public var server: String?         // set when the call goes through a connection
    public var paths: [String] = []    // files read or written
    public var by: NodeID?             // the subagent that made it
    public var lines: LineChange?      // the lines a write call adds and removes, from the tool input. Chart 5 reads it

    public init(
        id: ToolCallID, tool: String, verb: ToolVerb, summary: String,
        server: String? = nil, paths: [String] = [], by: NodeID? = nil, lines: LineChange? = nil
    ) {
        self.id = id
        self.tool = tool
        self.verb = verb
        self.summary = summary
        self.server = server
        self.paths = paths
        self.by = by
        self.lines = lines
    }
}

public enum Reading: Codable, Sendable, Equatable {
    case name(String)                  // the name the person set
    case agentName(String)             // the agent's current name for the session
    case title(String)                 // the title the agent generated
    case pid(Int32)
    case model(String), folder(String), branch(String?), review(Review?)
    case tokens(TokenCount)            // one message's usage. The reducer adds it (C-2)
    case context(Double)
    case cost(Decimal)                 // the real total, from the status line. It replaces any estimate
    case estimatedCost(Decimal)        // one message's estimated cost. Added while no real cost has arrived (C-2)
    case tasks(TaskProgress), lines(LineChange)
    case ports([UInt16]), compacting(Bool)
    case terminal(TerminalRef?)        // nil clears it: the session's process is in no terminal any more
    case transcript(String)            // the transcript path, for the chat footer (C-2)
}

// MARK: - Types the events name

public struct EventID: Hashable, Codable, Sendable, RawName { public let raw: String; public init(raw: String) { self.raw = raw } }
public struct ToolCallID: Hashable, Codable, Sendable, RawName { public let raw: String; public init(raw: String) { self.raw = raw } }

/// What a provider knows about a node at first sight.
public struct NodeSeed: Codable, Sendable, Equatable {
    public var kind: NodeKind
    public var project: ProjectID
    public var owner: NodeID?          // nil for sessions
    public var hints: NameHints

    public init(kind: NodeKind, project: ProjectID, owner: NodeID? = nil, hints: NameHints = NameHints()) {
        self.kind = kind
        self.project = project
        self.owner = owner
        self.hints = hints
    }
}

/// What the Namer picks a name from. It takes the first that exists, in this order.
public struct NameHints: Codable, Sendable, Hashable {
    public var chosen: String?         // the name the person set
    public var agent: String?          // the agent's current name for the session
    public var title: String?          // the title the agent generated for the session
    public var prompt: String?         // the first prompt, as one line
    public var folder: String?         // the folder name

    public init(chosen: String? = nil, agent: String? = nil, title: String? = nil, prompt: String? = nil, folder: String? = nil) {
        self.chosen = chosen
        self.agent = agent
        self.title = title
        self.prompt = prompt
        self.folder = folder
    }
}

/// A prompt, or a message from another session, that began a turn.
public struct TurnStart: Codable, Sendable, Equatable {
    public var summary: String         // one line of the text
    public var hash: String?           // SHA-1 of the text. Chat send matches a held message with it
    public var from: NodeID?           // the sending session, for an inbound message

    public init(summary: String, hash: String? = nil, from: NodeID? = nil) {
        self.summary = summary
        self.hash = hash
        self.from = from
    }
}

public enum ToolVerb: String, Codable, Sendable, CaseIterable {
    case read, write, run, search, fetch, spawn, message, call, other
}

public enum ToolOutcome: Codable, Sendable, Equatable {
    case ok(String)                    // one-line summary of the result
    case failed(String)                // one-line summary of the failure
}

/// Why an agent stopped mid-turn for a person.
public enum Blocker: Codable, Sendable, Equatable {
    case permission(PermissionRequest)
    case question(ToolCall)            // AskUserQuestion
    case plan(ToolCall)                // plan approval
}

public struct PermissionRequest: Codable, Sendable, Equatable {
    public var id: PermissionID
    public var call: ToolCall
    public var suggestion: String?     // the agent's first permission suggestion. allowAlways builds on it
    public var input: String?          // the compact tool input, for the inspector card (C-2)

    public init(id: PermissionID, call: ToolCall, suggestion: String? = nil, input: String? = nil) {
        self.id = id
        self.call = call
        self.suggestion = suggestion
        self.input = input
    }
}

public enum TurnEnd: Codable, Sendable, Equatable {
    case ok
    case failed(String)                // the reason
    case interrupted
}

/// One end of a message between two sessions. The Message chart pairs the ends by hash.
public struct MessageEnd: Codable, Sendable, Equatable {
    public var hash: String            // SHA-1 of the message text
    public var summary: String
    public var peer: NodeID?           // the other session, when known

    public init(hash: String, summary: String, peer: NodeID? = nil) {
        self.hash = hash
        self.summary = summary
        self.peer = peer
    }
}

public enum Lifecycle: Codable, Sendable, Equatable {
    case launched
    case setupApplied(step: String)    // SetupStep.id
    case setupFailed(step: String, reason: String)
    case setupListed(step: String)     // a provider still lists this step in setupSteps(). Chart 13 starts or resets it
    case loaded
    case caughtUp
    case quitRequested
    case drained
}

/// A timer of the runtime. It comes back as `.timer(TimerID)` when it fires.
public struct TimerID: Hashable, Codable, Sendable {
    public var chart: String           // the Chart.id that owns it
    public var instance: String        // the chart instance that owns it
    public var name: String            // an `after` row, or a name the chart picks

    public init(chart: String, instance: String, name: String) {
        self.chart = chart
        self.instance = instance
        self.name = name
    }
}

extension EventKind {
    /// The case name. Chart tables key their transitions on it.
    public var name: Trigger {
        switch self {
        case .appeared: "appeared"
        case .turnStarted: "turnStarted"
        case .toolStarted: "toolStarted"
        case .toolEnded: "toolEnded"
        case .blocked: "blocked"
        case .unblocked: "unblocked"
        case .turnEnded: "turnEnded"
        case .slept: "slept"
        case .vanished: "vanished"
        case .exited: "exited"
        case .ended: "ended"
        case .measured: "measured"
        case .linked: "linked"
        case .messageSent: "messageSent"
        case .messageReceived: "messageReceived"
        case .messageRefused: "messageRefused"
        case .usageWindow: "usageWindow"
        case .providerChanged: "providerChanged"
        case .agentNotifies: "agentNotifies"
        case .intent: "intent"
        case .timer: "timer"
        case .commandEnded: "commandEnded"
        case .lifecycle: "lifecycle"
        case .unknown: "unknown"
        }
    }
}
