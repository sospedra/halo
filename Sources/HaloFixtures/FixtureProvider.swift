import Foundation
import HaloKit

/// How fast a fixture log replays.
public enum ReplaySpeed: Sendable, Equatable {
    case instant                 // no wait between events
    case times(Double)           // the recorded gaps, divided by this factor

    /// The wait before an event that was recorded `gap` seconds after the one before it.
    public func wait(after gap: TimeInterval) -> Duration {
        guard case .times(let factor) = self, factor > 0, gap > 0 else { return .zero }
        return .milliseconds(Int64((gap / factor * 1000).rounded()))
    }
}

/// An agent provider that replays a recorded log of events, one JSON object per line.
/// Tests use it to prove the provider boundary (R18). `--replay` runs the app on it.
public struct FixtureProvider: AgentProvider {
    public let id: ProviderID
    public let log: URL
    public let speed: ReplaySpeed

    public var displayName: String { "Fixture replay" }
    public var capabilities: Capabilities { [] }

    public init(log: URL, speed: ReplaySpeed = .times(10), id: ProviderID = ProviderID("fixture")) {
        self.log = log
        self.speed = speed
        self.id = id
    }

    /// Every event of a log, in file order.
    public static func load(_ log: URL) throws -> [Event] {
        let text = String(decoding: try Data(contentsOf: log), as: UTF8.self)
        let decoder = HaloJSON.decoder()
        return try text.split(whereSeparator: \.isNewline).map { line in
            try decoder.decode(Event.self, from: Data(line.utf8))
        }
    }

    public func events() -> AsyncStream<Event> {
        let log = log
        let speed = speed
        return AsyncStream { continuation in
            let task = Task {
                await Self.replay(log, speed, into: continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func replay(_ log: URL, _ speed: ReplaySpeed, into continuation: AsyncStream<Event>.Continuation) async {
        guard let events = try? load(log) else { return }
        var previous: Date?
        for event in events {
            let wait = speed.wait(after: previous.map { event.at.timeIntervalSince($0) } ?? 0)
            if wait > .zero { try? await Task.sleep(for: wait) }
            if Task.isCancelled { return }
            continuation.yield(event)
            previous = event.at
        }
    }

    public func perform(_ command: Command) async -> CommandResult { .unsupported }
    public func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    public func owner(of process: ProcessSighting) -> NodeID? { nil }
    public func setupSteps() async -> [SetupStep] { [] }
    public func apply(_ step: SetupStep) async throws {}

    public func health() async -> [Check] {
        let readable = FileManager.default.isReadableFile(atPath: log.path)
        return [Check(name: "fixture log", passed: readable, detail: log.lastPathComponent)]
    }
}
