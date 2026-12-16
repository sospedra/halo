import HaloKit
import XCTest

final class RuntimeTests: XCTestCase {
    func test_newWorldHoldsNoNodeAndNoCoreState() {
        let world = World(at: .distantPast)
        XCTAssertTrue(world.nodes.isEmpty)
        XCTAssertEqual(world.core, "")
    }
}
