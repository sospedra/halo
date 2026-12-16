import Foundation
import HaloKit
import HaloSystem
import XCTest

/// The system scheduler on its own clock. Each check orders the timer that must fire after the one
/// that must not, so an assertion reads only the order of two timers.
final class SystemSchedulerTests: XCTestCase {
    private let soon = TimerID(chart: "session", instance: "a", name: "soon")
    private let late = TimerID(chart: "session", instance: "a", name: "late")

    func test_aDueTimerFiresOnceToEveryListener() async {
        let scheduler = SystemScheduler()
        var first = scheduler.fired().makeAsyncIterator()
        var second = scheduler.fired().makeAsyncIterator()

        scheduler.start(soon, after: .zero)
        let heardFirst = await first.next()
        let heardSecond = await second.next()
        XCTAssertEqual(heardFirst, soon)
        XCTAssertEqual(heardSecond, soon)
    }

    func test_aCancelledTimerNeverFires() async {
        let scheduler = SystemScheduler()
        var fired = scheduler.fired().makeAsyncIterator()

        scheduler.start(late, after: .milliseconds(50))
        scheduler.cancel(late)
        scheduler.start(soon, after: .milliseconds(100))
        let heard = await fired.next()
        XCTAssertEqual(heard, soon)
    }

    func test_aRestartedTimerFiresOnlyOnItsNewDelay() async {
        let scheduler = SystemScheduler()
        var fired = scheduler.fired().makeAsyncIterator()

        scheduler.start(late, after: .milliseconds(50))
        scheduler.start(late, after: .seconds(3600))
        scheduler.start(soon, after: .milliseconds(100))
        let heard = await fired.next()
        XCTAssertEqual(heard, soon)
        scheduler.cancel(late)
    }

    func test_nowIsTheSystemTime() {
        let before = Date()
        let now = SystemScheduler().now()
        XCTAssertGreaterThanOrEqual(now, before)
    }
}
