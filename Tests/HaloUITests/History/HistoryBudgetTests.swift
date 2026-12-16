import Foundation
import HaloKit
import HaloUI
import XCTest

/// R9 budget, as the History screen sees it: a scrub on the 30-day range, from the playhead's move to the graph
/// showing `Hub.world(at:)`, in 100 ms in the last 24 hours and in 300 ms before that.
/// The hub replays from in-memory snapshots through the reducer, as LocalHub does from the store.
/// test_R9_seekMeetsBudgetOnThirtyDays measures the store's own seek. The gate runs this test in release mode.
@MainActor final class HistoryBudgetTests: XCTestCase {
    func test_R9_historySeekWithinBudgetOnThirtyDays() async throws {
        #if DEBUG
        throw XCTSkip("Run with -c release: swift test -c release --filter test_R9_historySeekWithinBudgetOnThirtyDays")
        #else
        let window = HistoryWindow(hub: Month.hub(), now: Month.end)
        await window.open()
        window.history.choose(range: .month)
        await window.history.settle()
        XCTAssertLessThanOrEqual(window.history.tape.interval.start, Month.end.addingTimeInterval(-29 * 24 * 3_600))

        let recent = try await seek(window, hoursBack: [1, 6, 23])
        let older = try await seek(window, hoursBack: [2 * 24, 15 * 24, 29 * 24])
        print("R9 History seek, slowest in the last 24 h: \(recent), before: \(older)")
        XCTAssertLessThanOrEqual(recent, .milliseconds(100))
        XCTAssertLessThanOrEqual(older, .milliseconds(300))
        #endif
    }

    /// Scrubs to 1 s before each whole hour back from the end, the worst case of its snapshot gap.
    /// Returns the slowest scrub, from the call to the scene showing the World of that moment.
    private func seek(_ window: HistoryWindow, hoursBack: [Int]) async throws -> Duration {
        var slowest = Duration.zero
        for hours in hoursBack {
            let moment = Month.end.addingTimeInterval(-Double(hours) * 3_600 - 1)
            let took = await ContinuousClock().measure {
                window.history.scrub(to: moment)
                await window.history.settle()
            }
            XCTAssertEqual(window.history.scene.world.at, moment, "seek \(hours) h back")
            XCTAssertEqual(window.history.playhead, moment)
            slowest = max(slowest, took)
        }
        return slowest
    }
}
