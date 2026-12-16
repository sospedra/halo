import Foundation
import HaloKit

/// The hub as it stood at one moment, for the inspector of a replay. It serves the World of that moment,
/// the transcript up to it and the events before it. It streams no patch, and it refuses every intent:
/// the past changes nothing.
public struct MomentHub: Hub {
    public static let refusal = "History shows the past. Press ⌘L to return to live."

    public let base: any Hub
    public let moment: Date
    public let fixed: World

    public init(base: any Hub, world: World) {
        self.base = base
        moment = world.at
        fixed = world
    }

    public func world() async -> World { fixed }

    public func patches() -> AsyncStream<WorldPatch> {
        AsyncStream { $0.finish() }
    }

    public func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult {
        .refused(Self.refusal)
    }

    /// The newest items at or before the moment, newest first. It pages back through newer items to reach them.
    public func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        var cursor = page.before
        var found: [TranscriptItem] = []
        for _ in 0..<HistoryMetrics.pagesBack {
            let batch = try await base.transcript(node, Page(before: cursor, limit: page.limit))
            found += batch.filter { $0.at <= moment }
            guard found.count < page.limit, batch.count == page.limit, let oldest = batch.last else { break }
            cursor = oldest.id
        }
        return Array(found.prefix(page.limit))
    }

    public func world(at moment: Date) async throws -> World {
        try await base.world(at: min(moment, self.moment))
    }

    public func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] {
        guard range.start <= moment else { return [] }
        return try await base.events(in: DateInterval(start: range.start, end: min(range.end, moment)), about: node)
    }

    public func health() async -> [ProviderID: [Check]] {
        await base.health()
    }
}
