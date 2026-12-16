#if DEBUG
import Foundation
import HaloKit

/// A hub that serves one fixed World from a JSON file, for SwiftUI previews and snapshot tests.
/// It exists in debug builds only.
public struct PreviewHub: Hub {
    public let fixed: World

    public init(world: World) { fixed = world }

    public init(contentsOf file: URL) throws {
        fixed = try HaloJSON.decoder().decode(World.self, from: Data(contentsOf: file))
    }

    /// A World of `Fixtures/worlds`: "busy", "empty" or "needs-you".
    public static func fixture(_ name: String) throws -> PreviewHub {
        try PreviewHub(contentsOf: fixtures.appending(path: "worlds/\(name).json"))
    }

    /// The Fixtures folder of this checkout. This file is Sources/HaloUI/PreviewHub.swift.
    static var fixtures: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Fixtures")
    }

    public func world() async -> World { fixed }
    public func patches() -> AsyncStream<WorldPatch> { AsyncStream { $0.finish() } }
    public func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult { .refused("A preview changes nothing.") }
    public func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    public func world(at moment: Date) async throws -> World { fixed }
    public func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { [] }
    public func health() async -> [ProviderID: [Check]] { [:] }
}
#endif
