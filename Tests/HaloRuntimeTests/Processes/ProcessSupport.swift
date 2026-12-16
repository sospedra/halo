import Darwin
import Foundation
import HaloKit
import HaloRuntime
import XCTest

/// A process tracker whose sightings the test sends.
final class ScriptedTracker: ProcessTracker, @unchecked Sendable {
    private let stream: AsyncStream<ProcessSighting>
    private let door: AsyncStream<ProcessSighting>.Continuation

    init() {
        (stream, door) = AsyncStream.makeStream(of: ProcessSighting.self)
    }

    func sightings() -> AsyncStream<ProcessSighting> { stream }

    func send(_ sightings: ProcessSighting...) {
        for sighting in sightings { door.yield(sighting) }
    }
}

/// A provider that owns a process by the inbox socket in its environment or by its PID, as `owner(of:)` answers.
struct SessionOwner: AgentProvider {
    static let socketVariable = "CLAUDE_CODE_MESSAGING_SOCKET"
    var sockets: [String: NodeID] = [:]
    var pids: [Int32: NodeID] = [:]

    var id: ProviderID { ProviderID("claude-code") }
    var displayName: String { "Owner" }
    var capabilities: Capabilities { [] }
    func events() -> AsyncStream<Event> { AsyncStream { $0.finish() } }
    func perform(_ command: Command) async -> CommandResult { .unsupported }
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func owner(of process: ProcessSighting) -> NodeID? {
        process.environment[Self.socketVariable].flatMap { sockets[$0] } ?? pids[process.pid]
    }
    func setupSteps() async -> [SetupStep] { [] }
    func apply(_ step: SetupStep) async throws {}
    func health() async -> [Check] { [] }
}

/// Builds sightings and agent events, and waits on the World of a runtime.
enum Processes {
    static let claude = ProviderID("claude-code")
    static let lantern = ProjectID("/Users/dev/code/lantern")
    static let session = NodeID("claude-code/session/s1")
    static let subagent = NodeID("claude-code/subagent/a1")

    static func node(_ pid: Int32, suffix: String = "") -> NodeID { NodeID("system/process/\(pid)\(suffix)") }

    static func new(_ pid: Int32, parent: Int32?, _ arguments: [String]) -> ProcessSighting {
        var sighting = ProcessSighting(pid: pid, command: arguments.first.map { URL(filePath: $0).lastPathComponent } ?? "", change: .new)
        sighting.parent = parent
        sighting.arguments = arguments
        return sighting
    }

    static func change(_ pid: Int32, _ change: ProcessSighting.Change) -> ProcessSighting {
        ProcessSighting(pid: pid, command: "", change: change)
    }

    /// A session that appeared, and its PID when known.
    static func agent(_ id: NodeID, pid: Int32? = nil) -> [Event] {
        let measured = pid.map { event("\(id.raw)/pid/\($0)", about: id, .measured(.pid($0))) }
        return [appeared(id, NodeSeed(kind: .session, project: lantern))] + (measured.map { [$0] } ?? [])
    }

    static func subagent(_ id: NodeID, of owner: NodeID) -> [Event] {
        [appeared(id, NodeSeed(kind: .subagent, project: lantern, owner: owner))]
    }

    static func appeared(_ id: NodeID, _ seed: NodeSeed) -> Event {
        var named = seed
        named.hints.agent = id.raw.split(separator: "/").last.map(String.init)
        return event("\(id.raw)/appeared", about: id, .appeared(named))
    }

    static func event(_ id: String, about subject: NodeID, _ kind: EventKind) -> Event {
        Event(id: EventID(id), at: day0, provider: claude, subject: subject, kind: kind)
    }

    static func look(_ id: NodeID, in world: World) -> NodeLook? {
        world.nodes[id].map { ChartLooks().look(of: $0) }
    }

    /// Polls the World until it passes the test, or the limit passes. Returns the last World read.
    @discardableResult
    static func world(of runtime: Runtime, within limit: Duration = .seconds(2), where test: (World) -> Bool) async -> World {
        let deadline = ContinuousClock.now + limit
        var world = await runtime.world
        while !test(world), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
            world = await runtime.world
        }
        return world
    }
}

/// A runtime with the real reducer, a provider that owns processes, and a process feed on a tracker.
class ProcessFeedTestCase: RuntimeTestCase {
    var runtime: Runtime!
    var feed: Task<Void, Never>?

    func start(owner: SessionOwner, tracker: any ProcessTracker) async throws {
        var parts = Runtime.Parts(reduce: HaloKit.reduce, journal: try journal(), scheduler: scheduler)
        parts.providers = ProviderRegistry([owner])
        parts.flushDelay = nil
        runtime = Runtime(parts)
        try await runtime.start()
        restart(on: tracker)
    }

    /// A new feed on a tracker, as after a relaunch of the app. The book starts empty, the World stays.
    /// The scripted processes run, whatever this Mac holds at their PIDs.
    func restart(on tracker: any ProcessTracker) {
        feed?.cancel()
        let feeding = ProcessFeed(runtime: runtime, tracker: tracker, alive: { _ in true })
        feed = Task { await feeding.run() }
    }

    func feed(_ events: [Event]) async {
        for event in events { await runtime.feed(event) }
    }

    override func tearDown() async throws {
        feed?.cancel()
        await runtime?.stop()
        try await super.tearDown()
    }
}
