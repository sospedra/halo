import HaloKit
import XCTest

final class AdapterTests: XCTestCase {
    func test_revertedStepUndoesTheChangeAndRevertsBack() {
        let hooks = SetupStep(id: "hooks", title: "Hooks", change: "Add Halo's hook entries")
        XCTAssertTrue(hooks.reverted.undoes)
        XCTAssertEqual(hooks.reverted.reverted, hooks)
    }
}
