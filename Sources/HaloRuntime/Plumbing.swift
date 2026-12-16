import Foundation

/// Sends each value to every stream that is open at that moment.
final class Broadcast<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var listeners: [UUID: AsyncStream<Value>.Continuation] = [:]

    func subscribe() -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self)
        let key = UUID()
        lock.withLock { listeners[key] = continuation }
        continuation.onTermination = { [weak self] _ in self?.drop(key) }
        return stream
    }

    func send(_ value: Value) {
        for listener in lock.withLock({ Array(listeners.values) }) { listener.yield(value) }
    }

    private func drop(_ key: UUID) {
        lock.withLock { listeners[key] = nil }
    }
}

/// Runs async jobs one at a time, in the order they came, away from the caller.
final class SerialLane: Sendable {
    typealias Job = @Sendable () async -> Void
    private let jobs: AsyncStream<Job>.Continuation

    init() {
        let (stream, jobs) = AsyncStream.makeStream(of: Job.self)
        self.jobs = jobs
        Task {
            for await job in stream { await job() }
        }
    }

    deinit { jobs.finish() }

    func enqueue(_ job: @escaping Job) { jobs.yield(job) }
}

/// The commands that wait for a provider's answer. A quit waits for them, up to a limit.
final class InFlight: @unchecked Sendable {
    private let lock = NSLock()
    private var running: [UUID: Task<Void, Never>] = [:]

    func start(_ work: @escaping @Sendable () async -> Void) {
        let key = UUID()
        lock.withLock {
            running[key] = Task {
                await work()
                self.end(key)
            }
        }
    }

    func settle(within limit: Duration) async {
        let tasks = lock.withLock { Array(running.values) }
        guard !tasks.isEmpty else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let once = Once(done)
            let deadline = Task {
                try? await Task.sleep(for: limit)
                once.resume()
            }
            Task {
                for task in tasks { await task.value }
                deadline.cancel()
                once.resume()
            }
        }
    }

    private func end(_ key: UUID) {
        lock.withLock { running[key] = nil }
    }
}

/// A continuation that the first of several callers resumes.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }

    func resume() {
        lock.withLock { continuation.take() }?.resume()
    }
}
