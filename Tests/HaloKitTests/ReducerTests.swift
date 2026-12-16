import HaloKit
import XCTest

final class ReducerTests: XCTestCase {
    func test_stubReducePersistsTheEventAndPublishesAPatch() {
        let at = Date(timeIntervalSinceReferenceDate: 1_000)
        let event = Event(id: EventID("e1"), at: at, provider: ProviderID("claude-code"), subject: NodeID("n1"), kind: .unblocked)
        let (world, effects) = reduce(World(at: .distantPast), event)
        XCTAssertEqual(world.at, at)
        XCTAssertEqual(effects, [.persist(event), .publish(WorldPatch(at: at))])
    }
}
