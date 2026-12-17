import Foundation
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

/// Review finding 20: the quit stores every event it reduced.
final class QuitReviewTests: RuntimeTestCase {
    /// An event that reaches the loop behind the drained snapshot, as a hook does during the quit, is reduced.
    /// The quit stores it too, so the next start replays a World that holds it.
    func test_review20_eventReducedAfterTheDrainedSnapshotIsStored() async throws {
        let store = try SQLiteStore(at: file)
        let answerAfterDrained = scripted { event in
            guard event.kind == .lifecycle(.drained) else { return [] }
            return [.command(ProviderID("gone"), .interrupt(NodeID("claude-code/session/a")))]
        }
        let runtime = try await started(parts(store, reduce: answerAfterDrained))
        await runtime.stop()

        let reduced = Tally.ids(of: await runtime.world)
        XCTAssertTrue(reduced.last?.hasPrefix("halo/commandEnded/") ?? false, "the answer came after drained")
        let stored = try await self.stored(store).map(\.id.raw)
        XCTAssertEqual(stored, reduced)
    }
}
