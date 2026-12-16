import Foundation
import HaloKit

/// A hub that serves a World, then streams the patches of a fixture file at a steady pace,
/// and notes the moment it hands each one over.
final class ReplayHub: Hub, @unchecked Sendable {
    let start: World
    let stream: [WorldPatch]
    let gap: Duration
    private let lock = NSLock()
    private var sentAt: [ContinuousClock.Instant] = []

    init(start: World, stream: [WorldPatch], gap: Duration) {
        self.start = start
        self.stream = stream
        self.gap = gap
    }

    /// The patches of a JSON Lines file, one WorldPatch per line.
    static func load(_ file: URL) throws -> [WorldPatch] {
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        let decoder = HaloJSON.decoder()
        return try text.split(whereSeparator: \.isNewline).map { try decoder.decode(WorldPatch.self, from: Data($0.utf8)) }
    }

    func sent(_ index: Int) -> ContinuousClock.Instant? {
        lock.withLock { index < sentAt.count ? sentAt[index] : nil }
    }

    private func markSent() {
        lock.withLock { sentAt.append(.now) }
    }

    func world() async -> World { start }

    func patches() -> AsyncStream<WorldPatch> {
        let stream = stream
        let gap = gap
        return AsyncStream { continuation in
            let task = Task.detached { [weak self] in
                for patch in stream {
                    try? await Task.sleep(for: gap)
                    if Task.isCancelled { break }
                    self?.markSent()
                    continuation.yield(patch)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult { .refused("A replay changes nothing.") }
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func world(at moment: Date) async throws -> World { start }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { [] }
    func health() async -> [ProviderID: [Check]] { [:] }
}
