import Foundation
import HaloKit
import HaloRuntime
import HaloSystem

extension SQLiteStore: Journal {}

/// A clock that moves only when the test says so. Due timers fire in deadline order.
final class ManualScheduler: Scheduler, @unchecked Sendable {
    private let lock = NSLock()
    private var clock: Date
    private var deadlines: [TimerID: Date] = [:]
    private var listeners: [AsyncStream<TimerID>.Continuation] = []

    init(now: Date) { clock = now }

    func now() -> Date { lock.withLock { clock } }
    func start(_ id: TimerID, after delay: Duration) {
        lock.withLock { deadlines[id] = clock.addingTimeInterval(delay.seconds) }
    }
    func cancel(_ id: TimerID) { lock.withLock { deadlines[id] = nil } }
    func fired() -> AsyncStream<TimerID> {
        let (stream, continuation) = AsyncStream.makeStream(of: TimerID.self)
        lock.withLock { listeners.append(continuation) }
        return stream
    }

    var pending: [TimerID: Date] { lock.withLock { deadlines } }

    func advance(by seconds: TimeInterval) {
        let (due, targets): ([TimerID], [AsyncStream<TimerID>.Continuation]) = lock.withLock {
            clock = clock.addingTimeInterval(seconds)
            let due = deadlines.filter { $0.value <= clock }.sorted { $0.value < $1.value }.map(\.key)
            for id in due { deadlines[id] = nil }
            return (due, listeners)
        }
        for id in due {
            for target in targets { target.yield(id) }
        }
    }
}

extension Duration {
    var seconds: TimeInterval { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

/// The real store, with a record of what the runtime asked of it, and a switch that fails appends.
actor RecordingJournal: Journal {
    let store: SQLiteStore
    private(set) var batches: [[EventID]] = []
    private(set) var snapshots = 0
    private(set) var prunes: [Date] = []
    var failsAppends = false

    init(_ store: SQLiteStore) { self.store = store }

    func setFailsAppends(_ fails: Bool) { failsAppends = fails }

    func append(_ events: [Event]) async throws {
        if failsAppends { throw CocoaError(.fileWriteOutOfSpace) }
        batches.append(events.map(\.id))
        try await store.append(events)
    }
    func events(after: EventID?, limit: Int) async throws -> [Event] { try await store.events(after: after, limit: limit) }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { try await store.events(in: range, about: node) }
    func saveSnapshot(_ world: World) async throws {
        snapshots += 1
        try await store.saveSnapshot(world)
    }
    func snapshot(before moment: Date) async throws -> World? { try await store.snapshot(before: moment) }
    func prune(olderThan cutoff: Date) async throws {
        prunes.append(cutoff)
        try await store.prune(olderThan: cutoff)
    }
    func contains(_ id: EventID) async throws -> Bool { try await store.contains(id) }
    func restorePoint() async throws -> (world: World?, events: [Event]) { try await store.restorePoint() }
    func seekPoint(before moment: Date) async throws -> (world: World?, events: [Event]) { try await store.seekPoint(before: moment) }
    func eraseHistory() async throws { try await store.eraseHistory() }
}

/// Values that a test awaits a few at a time, in the order they came, with no clock.
final class Inbox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: [Value] = []
    private var waiter: (count: Int, continuation: CheckedContinuation<[Value], Never>)?

    func put(_ value: Value) {
        let ready: (CheckedContinuation<[Value], Never>, [Value])? = lock.withLock {
            buffer.append(value)
            return takeIfReady()
        }
        if let (continuation, values) = ready { continuation.resume(returning: values) }
    }

    func next(_ count: Int = 1) async -> [Value] {
        await withCheckedContinuation { continuation in
            let ready: (CheckedContinuation<[Value], Never>, [Value])? = lock.withLock {
                waiter = (count, continuation)
                return takeIfReady()
            }
            if let (continuation, values) = ready { continuation.resume(returning: values) }
        }
    }

    var all: [Value] { lock.withLock { buffer } }

    private func takeIfReady() -> (CheckedContinuation<[Value], Never>, [Value])? {
        guard let waiter, buffer.count >= waiter.count else { return nil }
        let values = Array(buffer.prefix(waiter.count))
        buffer.removeFirst(waiter.count)
        self.waiter = nil
        return (waiter.continuation, values)
    }
}

/// An agent whose events the test sends, and whose answers the test sets.
struct FakeProvider: AgentProvider {
    let id: ProviderID
    let answer: CommandResult
    let commands = Inbox<Command>()
    let stream: AsyncStream<Event>
    let outbox: AsyncStream<Event>.Continuation
    var items: [TranscriptItem] = []
    var owns: Int32?

    init(_ id: String, answer: CommandResult = .done) {
        self.id = ProviderID(id)
        self.answer = answer
        (stream, outbox) = AsyncStream.makeStream(of: Event.self)
    }

    var displayName: String { "Fake \(id.raw)" }
    var capabilities: Capabilities { [.chat] }
    func events() -> AsyncStream<Event> { stream }
    func perform(_ command: Command) async -> CommandResult {
        commands.put(command)
        return answer
    }
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { items }
    func owner(of process: ProcessSighting) -> NodeID? {
        process.pid == owns ? NodeID("\(id.raw)/session/owner") : nil
    }
    func setupSteps() async -> [SetupStep] { [] }
    func apply(_ step: SetupStep) async throws {}
    func health() async -> [Check] { [] }
}

struct RecordingNotifier: Notifier {
    let log = Inbox<String>()
    func post(_ notice: Notice) async { log.put("post \(notice.id.raw)") }
    func retract(_ id: NoticeID) async { log.put("retract \(id.raw)") }
    func actions() -> AsyncStream<NoticeAction> { AsyncStream { $0.finish() } }
}

struct RecordingTerminal: TerminalBridge {
    let id: String
    let focused = Inbox<TerminalRef>()
    func locate(pid: Int32, tty: String?) async -> TerminalRef? { nil }
    func focus(_ ref: TerminalRef) async -> Bool {
        focused.put(ref)
        return true
    }
    func type(_ text: String, into ref: TerminalRef) async -> Bool { false }
}
