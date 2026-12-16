import Foundation

/// Hands each value to every open stream. Safe to call from any thread.
final class Broadcast<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var streams: [UUID: AsyncStream<Element>.Continuation] = [:]

    /// A new stream that first receives `replay`, then every later value.
    func subscribe(replay: [Element] = []) -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self)
        let key = UUID()
        continuation.onTermination = { [weak self] _ in self?.drop(key) }
        replay.forEach { continuation.yield($0) }
        lock.withLock { streams[key] = continuation }
        return stream
    }

    func yield(_ value: Element) {
        let open = lock.withLock { Array(streams.values) }
        open.forEach { $0.yield(value) }
    }

    func finish() {
        let open = lock.withLock {
            defer { streams = [:] }
            return Array(streams.values)
        }
        open.forEach { $0.finish() }
    }

    private func drop(_ key: UUID) {
        lock.withLock { streams[key] = nil }
    }
}
