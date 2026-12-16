#if !DEBUG
import Foundation
import HaloKit

/// HaloUI builds PreviewHub in debug builds only, and other tests of this target use it. The History budget test
/// runs in release mode, so this copy of its fixture surface lets the whole target build there.
struct PreviewHub: Hub {
    let fixed: World

    init(world: World) { fixed = world }

    init(contentsOf file: URL) throws {
        fixed = try HaloJSON.decoder().decode(World.self, from: Data(contentsOf: file))
    }

    static func fixture(_ name: String) throws -> PreviewHub {
        try PreviewHub(contentsOf: Checkout.fixtures.appending(path: "worlds/\(name).json"))
    }

    func world() async -> World { fixed }
    func patches() -> AsyncStream<WorldPatch> { AsyncStream { $0.finish() } }
    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult { .refused("A preview changes nothing.") }
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func world(at moment: Date) async throws -> World { fixed }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { [] }
    func health() async -> [ProviderID: [Check]] { [:] }
}
#endif
