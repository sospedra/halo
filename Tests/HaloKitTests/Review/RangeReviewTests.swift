import HaloKit
import XCTest

/// Review finding 06, the HaloKit part: numbers out of range from input data.
final class RangeReviewTests: XCTestCase {
    /// A date far out of range, such as a wake time read from a huge number, is written as the nearest
    /// of distantPast and distantFuture, and reads back.
    func test_review06_outOfRangeDatesEncodeWithoutATrap() throws {
        let cases: [(TimeInterval, Date)] = [(1e19, .distantFuture), (.infinity, .distantFuture), (-1e19, .distantPast)]
        for (seconds, expected) in cases {
            let data = try HaloJSON.encoder().encode(Wake(at: Date(timeIntervalSince1970: seconds)))
            XCTAssertEqual(try HaloJSON.decoder().decode(Wake.self, from: data).at, expected, "\(seconds)")
        }
    }

    /// A wake time far in the future starts a timer of bounded length, never a trap.
    func test_review06_farWakeStartsABoundedTimer() throws {
        let far = Wake(at: Date(timeIntervalSince1970: 1e19))
        let (world, effects) = ReviewKit.run(ReviewKit.live(Kit.node(state: "live.idle")), [.slept(far)])
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "live.sleeping")
        let span = try XCTUnwrap(effects.started[TimerID(chart: "session", instance: Kit.s1.raw, name: "wake")])
        XCTAssertGreaterThan(span, .seconds(3600))
    }

    /// A plan window read as used 1e19 with a reset 1e19 seconds away: the limit notice is written, never a trap.
    func test_review06_wildUsageReadingNotifiesWithoutATrap() {
        let wild = UsageWindow(name: "five_hour", used: 1e19, resetsAt: Date(timeIntervalSince1970: 1e19), length: 18_000)
        let (world, _) = ReviewKit.run(ReviewKit.live(), [.usageWindow(wild)], subject: ReviewKit.core)
        XCTAssertEqual(world.usage.first?.state, "limited")
    }
}
