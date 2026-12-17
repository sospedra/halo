import Foundation
import HaloKit

/// The core's serial event loop.
///
/// 1. Providers, the scheduler and the hub put events in one inbox. The loop takes them in arrival order.
/// 2. An event whose id the queue or the log already holds is dropped, so the World always matches the log.
/// 3. `reduce` returns the next World and its effects. The effect runner runs them.
/// 4. A persisted event waits at most `flushDelay`. Then one transaction writes the whole queue.
/// 5. Chart 10's timers and the quit make the loop save a snapshot or prune the log.
///
/// Only the loop changes the World and the queue. A snapshot follows a flush inside the loop,
/// so it holds exactly the events stored before it, and a restart applies no event twice.
public actor Runtime {
    enum Phase { case idle, running, stopped }

    /// The providers that have not reported their first scan yet, until all have.
    enum CatchUp {
        case waiting(Set<ProviderID>)
        case done
    }

    enum Work: Sendable {
        case apply(Source, Ack?)
        case flush(Ack?)
    }

    typealias Ack = CheckedContinuation<Bool, Never>

    public nonisolated let parts: Parts
    public private(set) var world: World
    private nonisolated let inbox: AsyncStream<Work>
    private nonisolated let door: AsyncStream<Work>.Continuation
    private nonisolated let broadcast: Broadcast<WorldPatch>
    private nonisolated let inFlight: InFlight
    private let runner: EffectRunner
    private var queue = PersistQueue()
    private var phase = Phase.idle
    private var catchUp: CatchUp
    private var loop: Task<Void, Never>?
    private var sources: [Task<Void, Never>] = []

    public init(_ parts: Parts) {
        let (inbox, door) = AsyncStream.makeStream(of: Work.self)
        let broadcast = Broadcast<WorldPatch>()
        let inFlight = InFlight()
        self.parts = parts
        self.inbox = inbox
        self.door = door
        self.broadcast = broadcast
        self.inFlight = inFlight
        world = parts.initial
        catchUp = .waiting(Set(parts.providers.all.map(\.id)))
        runner = EffectRunner(parts: parts, patches: broadcast, inFlight: inFlight) { door.yield(.apply(.answer($0, $1), nil)) }
    }

    // MARK: - Life

    /// Restores the World from the newest snapshot and the events stored after it, in silence.
    /// Then it takes lifecycle(.launched) and lifecycle(.loaded), reports the sessions that died while Halo
    /// was off, and starts the timers and the providers. With no provider, lifecycle(.caughtUp) follows at once.
    public func start() async throws {
        guard phase == .idle else { return }
        phase = .running
        do {
            let point = try await parts.journal.restorePoint()
            world = replay(point.events, onto: point.world ?? parts.initial, with: parts.reduce)
        } catch {
            phase = .idle
            throw error
        }
        let timers = parts.scheduler.fired()
        loop = Task { await drain() }
        await submit(.lifecycle(.launched))
        await submit(.lifecycle(.loaded))
        await reportDeadSessions()
        if parts.providers.all.isEmpty { await submit(.lifecycle(.caughtUp)) }
        sources = [listen(to: timers) { .timer($0) }] + parts.providers.all.map { listen(to: $0.events()) { .event($0) } }
    }

    /// A session that the restored World holds as live, and whose process no longer runs, gets `vanished`
    /// before any provider speaks. Chart 15 parks it, so the launch can offer to resume it.
    private func reportDeadSessions() async {
        let dead = world.runningSessions.filter { !parts.isRunning($0.process) }
        for session in dead {
            let id = EventID("\(ProcessFeed.provider.raw)/vanished/\(parts.newID())")
            await submit(.event(Event(id: id, at: parts.scheduler.now(), provider: ProcessFeed.provider, subject: session.node, kind: .vanished)))
        }
    }

    /// Quits the way chart 10 drains: quitRequested, the answers of the commands in flight, then drained.
    /// Both lifecycle events save a snapshot. Then the timers and the providers stop. The loop reduces what
    /// reached it behind the drained snapshot, and one last flush stores it, so the next start replays it.
    public func stop() async {
        guard phase == .running else { return }
        await submit(.lifecycle(.quitRequested))
        await inFlight.settle(within: parts.drainLimit)
        await submit(.lifecycle(.drained))
        phase = .stopped
        for source in sources { source.cancel() }
        door.finish()
        await loop?.value
        _ = await write()
    }

    // MARK: - Inputs

    /// Takes one event and returns once the loop has reduced it. False when the runtime does not run.
    @discardableResult
    public func feed(_ event: Event) async -> Bool {
        await submit(.event(event))
    }

    public func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult {
        await submit(.intent(intent, surface)) ? .accepted : .refused("Halo is not running")
    }

    /// Writes every reduced event now. False when the store failed or the runtime does not run.
    @discardableResult
    public func flush() async -> Bool {
        await enqueue { .flush($0) }
    }

    public nonisolated func patches() -> AsyncStream<WorldPatch> {
        broadcast.subscribe()
    }

    @discardableResult
    private func submit(_ source: Source) async -> Bool {
        await enqueue { .apply(source, $0) }
    }

    private func enqueue(_ work: (Ack) -> Work) async -> Bool {
        guard phase == .running else { return false }
        return await withCheckedContinuation { ack in
            if case .terminated = door.yield(work(ack)) { ack.resume(returning: false) }
        }
    }

    private func listen<Value: Sendable>(to stream: AsyncStream<Value>, as source: @escaping @Sendable (Value) -> Source) -> Task<Void, Never> {
        let door = door
        return Task {
            for await value in stream { door.yield(.apply(source(value), nil)) }
        }
    }

    // MARK: - The loop

    private func drain() async {
        for await work in inbox { await perform(work) }
    }

    private func perform(_ work: Work) async {
        switch work {
        case .apply(let source, let ack):
            await apply(stamp(source))
            ack?.resume(returning: true)
        case .flush(let ack):
            let written = await write()
            ack?.resume(returning: written)
        }
    }

    private func apply(_ event: Event) async {
        guard await isNew(event.id) else { return }
        guard !Absorbed.holds(event) else { return await absorb(event) }
        let (next, effects) = parts.reduce(World.taken(from: &world), event)
        world = next
        runner.run(effects, into: &queue)
        armFlush()
        guard let chore = Chore(after: event, in: world) else { return }
        await run(chore)
    }

    /// Stores a provider's first scan report. After the last provider's report, feeds one caughtUp.
    private func absorb(_ event: Event) async {
        queue.push(event)
        armFlush()
        guard case .waiting(let missing) = catchUp else { return }
        let left = missing.subtracting([event.provider])
        catchUp = left.isEmpty ? .done : .waiting(left)
        guard left.isEmpty else { return }
        await apply(made(.lifecycle(.caughtUp), about: .core))
    }

    private func isNew(_ id: EventID) async -> Bool {
        guard !queue.holds(id) else { return false }
        let stored = (try? await parts.journal.contains(id)) ?? false
        return !stored
    }

    private func stamp(_ source: Source) -> Event {
        switch source {
        case .event(let event): event
        case .intent(let intent, let surface): made(.intent(intent, from: surface), about: Subject.of(intent, in: world))
        case .timer(let id): made(.timer(id), about: NodeID(id.instance))
        case .answer(let command, let result): made(.commandEnded(command, result), about: Subject.of(command, in: world))
        case .lifecycle(let step): made(.lifecycle(step), about: .core)
        }
    }

    private func made(_ kind: EventKind, about subject: NodeID) -> Event {
        Event(id: EventID("halo/\(kind.name)/\(parts.newID())"), at: parts.scheduler.now(), provider: .halo, subject: subject, kind: kind)
    }

    // MARK: - The store

    private func armFlush() {
        guard let delay = parts.flushDelay, !queue.armed, !queue.events.isEmpty else { return }
        queue.armed = true
        let door = door
        Task {
            try? await Task.sleep(for: delay)
            door.yield(.flush(nil))
        }
    }

    /// Writes the queue in one transaction. After a failure the events stay queued for the next flush.
    private func write() async -> Bool {
        queue.armed = false
        guard !queue.events.isEmpty else { return true }
        do {
            try await parts.journal.append(queue.events)
            queue.clear()
            return true
        } catch {
            armFlush()
            return false
        }
    }

    private func run(_ chore: Chore) async {
        switch chore {
        case .snapshot: await saveSnapshot()
        case .prune(let cutoff): await prune(olderThan: cutoff)
        case .erase: await erase()
        case .armSummary: armSummary()
        }
    }

    /// Privacy › Erase history. A flush first, then the store drops the past, then one snapshot of the World
    /// as it is now keeps the graph and the settings for the next start.
    private func erase() async {
        guard await write() else { return }
        try? await parts.journal.eraseHistory()
        try? await parts.journal.saveSnapshot(world)
    }

    /// While Core is live, the daily summary fires at the local time of its setting, or never when it is off.
    private func armSummary() {
        let now = parts.scheduler.now()
        guard DailySummary.runs(in: world), let delay = SummaryClock.delay(world.settings, now: now, calendar: parts.calendar) else {
            return parts.scheduler.cancel(DailySummary.timer)
        }
        parts.scheduler.start(DailySummary.timer, after: delay)
    }

    /// A flush first, so the old events still in the queue go too.
    private func prune(olderThan cutoff: Date) async {
        _ = await write()
        try? await parts.journal.prune(olderThan: cutoff)
    }

    /// A snapshot only after a complete flush, so it never holds an event the log lacks.
    private func saveSnapshot() async {
        guard await write() else { return }
        try? await parts.journal.saveSnapshot(world)
    }
}
