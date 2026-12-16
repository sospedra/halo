import Foundation
import HaloKit
import XCTest

/// A hub that serves one fixed World and changes nothing, in debug and release builds alike.
struct FixedHub: Hub {
    let fixed: World

    func world() async -> World { fixed }
    func patches() -> AsyncStream<WorldPatch> { AsyncStream { $0.finish() } }
    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult { .refused("A fixed hub changes nothing.") }
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func world(at moment: Date) async throws -> World { fixed }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { [] }
    func health() async -> [ProviderID: [Check]] { [:] }
}

extension World {
    /// The id of the node with this name. Fails the test when there is none.
    func named(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> NodeID {
        try XCTUnwrap(nodes.values.first { $0.name == name }?.id, "no node named \(name)", file: file, line: line)
    }
}
