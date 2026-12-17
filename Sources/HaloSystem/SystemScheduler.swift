import Foundation
import HaloKit

/// The timers of the runtime on the system clock. A timer that fires returns through `fired()`.
/// Starting a timer that runs already restarts it. Durations run on the continuous clock, so a timer
/// that comes due while the Mac sleeps fires at wake.
public final class SystemScheduler: Scheduler, @unchecked Sendable {
    private struct Running {
        let token: UUID
        let task: Task<Void, Never>
    }

    private let lock = NSLock()
    private var running: [TimerID: Running] = [:]
    private var listeners: [UUID: AsyncStream<TimerID>.Continuation] = [:]

    public init() {}

    public func now() -> Date { Date() }

    /// The task starts inside the lock, so a timer due at once fires only after its token is recorded.
    public func start(_ id: TimerID, after delay: Duration) {
        let replaced = lock.withLock {
            let token = UUID()
            let task = Task { [weak self] in
                try? await Task.sleep(for: delay)
                self?.fire(id, token)
            }
            return running.updateValue(Running(token: token, task: task), forKey: id)
        }
        replaced?.task.cancel()
    }

    public func cancel(_ id: TimerID) {
        lock.withLock { running.removeValue(forKey: id) }?.task.cancel()
    }

    public func fired() -> AsyncStream<TimerID> {
        let (stream, continuation) = AsyncStream.makeStream(of: TimerID.self)
        let key = UUID()
        lock.withLock { listeners[key] = continuation }
        continuation.onTermination = { [weak self] _ in self?.stopListening(key) }
        return stream
    }

    private func fire(_ id: TimerID, _ token: UUID) {
        let targets: [AsyncStream<TimerID>.Continuation] = lock.withLock {
            guard running[id]?.token == token else { return [] }
            running[id] = nil
            return Array(listeners.values)
        }
        for listener in targets { listener.yield(id) }
    }

    private func stopListening(_ key: UUID) {
        lock.withLock { listeners[key] = nil }
    }
}
