// HaloKit/Ports.swift
import Foundation

/// 1. An agent. One module per agent implements this and nothing else.
public protocol AgentProvider: Sendable {
    var id: ProviderID { get }
    var displayName: String { get }                               // "Claude Code"
    var capabilities: Capabilities { get }
    func events() -> AsyncStream<Event>                           // all the agent does, already normalized
    func perform(_ command: Command) async -> CommandResult
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem]
    func owner(of process: ProcessSighting) -> NodeID?            // which of its sessions started this process
    func setupSteps() async -> [SetupStep]                        // what it must install, shown for consent
    func apply(_ step: SetupStep) async throws
    func health() async -> [Check]                                // for halo doctor
}

public struct Capabilities: OptionSet, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let permissions   = Capabilities(rawValue: 1 << 0)
    public static let chat          = Capabilities(rawValue: 1 << 1)
    public static let start         = Capabilities(rawValue: 1 << 2)
    public static let resume        = Capabilities(rawValue: 1 << 3)
    public static let interrupt     = Capabilities(rawValue: 1 << 4)
    public static let subagents     = Capabilities(rawValue: 1 << 5)
    public static let usageWindows  = Capabilities(rawValue: 1 << 6)
    public static let cost          = Capabilities(rawValue: 1 << 7)
    public static let tasks         = Capabilities(rawValue: 1 << 8)
    public static let notifications = Capabilities(rawValue: 1 << 9)
}

/// 2. The one door for every surface: window, menu bar, notifications, command line.
///    A remote control is a new surface on this same door.
public protocol Hub: Sendable {
    func world() async -> World
    func patches() -> AsyncStream<WorldPatch>
    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem]
    func world(at moment: Date) async throws -> World             // History
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event]
    func health() async -> [ProviderID: [Check]]                  // C-3: each provider's checks, for halo doctor
}

/// 3. A terminal. It finds and focuses the tab a session runs in.
public protocol TerminalBridge: Sendable {
    var id: String { get }                                        // "apple-terminal", "iterm2"
    func locate(pid: Int32, tty: String?) async -> TerminalRef?
    func focus(_ ref: TerminalRef) async -> Bool
    func type(_ text: String, into ref: TerminalRef) async -> Bool // false when the terminal cannot
}

public protocol Store: Sendable {
    func append(_ events: [Event]) async throws                   // idempotent on Event.id
    func events(after: EventID?, limit: Int) async throws -> [Event]
    func events(in: DateInterval, about: NodeID?) async throws -> [Event]
    func saveSnapshot(_ world: World) async throws
    func snapshot(before: Date) async throws -> World?
    func prune(olderThan: Date) async throws
}
public protocol ProcessTracker: Sendable {
    func sightings() -> AsyncStream<ProcessSighting>              // new, ports changed, exited(status)
}
public protocol SourceControl: Sendable {
    func branch(in folder: String) async -> String?
    func review(in folder: String) async -> Review?               // nil when there is no pull request or no gh
}
public protocol Notifier: Sendable {
    func post(_ notice: Notice) async
    func retract(_ id: NoticeID) async
    func actions() -> AsyncStream<NoticeAction>                   // a button pressed on a notification
}
public protocol Scheduler: Sendable {
    func now() -> Date
    func start(_ id: TimerID, after: Duration)
    func cancel(_ id: TimerID)
    func fired() -> AsyncStream<TimerID>
}

// MARK: - Types the interfaces name

/// A page of a transcript. The first page is the newest. `before` asks for the page older than that item.
public struct Page: Codable, Sendable, Hashable {
    public var before: String?                                    // TranscriptItem.id
    public var limit: Int
    public init(before: String? = nil, limit: Int = 50) {
        self.before = before
        self.limit = limit
    }
}

/// One row of a transcript: a user turn, assistant text, thinking, a folded tool call, or a message from another
/// session. A tool row with no `tool` is a line the agent's program wrote for itself, such as a slash command.
public struct TranscriptItem: Identifiable, Codable, Sendable, Equatable {
    public enum Role: String, Codable, Sendable { case user, assistant, tool, peer, thinking }
    public let id: String
    public var at: Date
    public var role: Role
    public var text: String                                       // Markdown
    public var tool: ToolCall?                                    // for a tool row
    public var from: NodeID?                                      // for a peer row

    public init(id: String, at: Date, role: Role, text: String, tool: ToolCall? = nil, from: NodeID? = nil) {
        self.id = id
        self.at = at
        self.role = role
        self.text = text
        self.tool = tool
        self.from = from
    }
}

/// What the process tracker saw about one process.
public struct ProcessSighting: Codable, Sendable, Equatable {
    public enum Change: Codable, Sendable, Equatable {
        case new
        case ports([UInt16])
        case exited(status: Int32)
    }
    public var pid: Int32
    public var parent: Int32?
    public var command: String                                    // the executable name
    public var arguments: [String] = []
    public var environment: [String: String] = [:]
    public var folder: String?                                    // the working folder
    public var change: Change

    public init(pid: Int32, command: String, change: Change) {
        self.pid = pid
        self.command = command
        self.change = change
    }
}

/// A change a provider makes to its agent's setup, shown for consent before it applies.
public struct SetupStep: Identifiable, Codable, Sendable, Hashable {
    public let id: String                                         // "hooks", "statusLine", "notifications"
    public var title: String
    public var change: String                                     // the exact change, as the person reads it
    public var undoes: Bool                                       // true when this step reverts the change

    public init(id: String, title: String, change: String, undoes: Bool = false) {
        self.id = id
        self.title = title
        self.change = change
        self.undoes = undoes
    }

    /// The step that undoes this one.
    public var reverted: SetupStep {
        SetupStep(id: id, title: title, change: change, undoes: !undoes)
    }
}

/// One check of `halo doctor`.
public struct Check: Codable, Sendable, Equatable {
    public var name: String
    public var passed: Bool
    public var detail: String
    public var fix: String?                                       // the command that fixes a failure

    public init(name: String, passed: Bool, detail: String, fix: String? = nil) {
        self.name = name
        self.passed = passed
        self.detail = detail
        self.fix = fix
    }
}

public enum IntentResult: Codable, Sendable, Equatable {
    case accepted
    case refused(String)
}

/// A button pressed on a notification.
public struct NoticeAction: Codable, Sendable, Hashable {
    public var notice: NoticeID
    public var choice: NoticeChoice
    public init(notice: NoticeID, choice: NoticeChoice) {
        self.notice = notice
        self.choice = choice
    }
}
