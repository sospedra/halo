import Foundation
import HaloKit

/// The hub inside the app's own process. Every surface reads the World and sends intents through it.
public struct LocalHub: Hub {
    public enum Failure: Error, Equatable {
        case unknownNode(NodeID)
    }

    public let runtime: Runtime

    public init(_ runtime: Runtime) {
        self.runtime = runtime
    }

    public func world() async -> World {
        await runtime.world
    }

    /// Subscribe before reading `world()`, so no patch falls between the two.
    public func patches() -> AsyncStream<WorldPatch> {
        runtime.patches()
    }

    public func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult {
        await runtime.send(intent, from: surface)
    }

    /// The node's transcript, from the provider the node comes from.
    public func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        let owner = await runtime.world.nodes[node]?.provider
        guard let provider = owner.flatMap({ runtime.parts.providers[$0] }) else { throw Failure.unknownNode(node) }
        return try await provider.transcript(node, page)
    }

    /// The World at a past moment: the newest snapshot at or before it, then the events after it up to the moment.
    public func world(at moment: Date) async throws -> World {
        await runtime.flush()
        let parts = runtime.parts
        let point = try await parts.journal.seekPoint(before: moment)
        return replay(point.events, onto: point.world ?? parts.initial, with: parts.reduce)
    }

    public func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] {
        await runtime.flush()
        return try await runtime.parts.journal.events(in: range, about: node)
    }
}
