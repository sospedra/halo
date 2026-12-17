import Foundation
import HaloKit
import HaloSystem
import XCTest

/// Review finding 13: a timer's task can run before `start` records the timer.
final class SchedulerReviewTests: XCTestCase {
    /// Many timers come due at once, as overdue timers do after a restart. Every one fires.
    /// A sentinel ends the wait when one is lost.
    func test_review13_everyOverdueTimerFires() async {
        let scheduler = SystemScheduler()
        var fired = scheduler.fired().makeAsyncIterator()
        let count = 20_000
        let sentinel = TimerID(chart: "core", instance: "core", name: "sentinel")
        for index in 0..<count {
            scheduler.start(TimerID(chart: "session", instance: "s\(index)", name: "wake"), after: .zero)
        }
        scheduler.start(sentinel, after: .seconds(5))
        var heard = 0
        while heard < count, let id = await fired.next(), id != sentinel { heard += 1 }
        scheduler.cancel(sentinel)
        XCTAssertEqual(heard, count)
    }
}
