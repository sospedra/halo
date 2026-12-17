import HaloKit
import HaloRuntime
import XCTest

/// Review finding 06, the HaloRuntime part: Export diagnostics writes any World a provider could report.
final class DiagnosticsReviewTests: XCTestCase {
    func test_review06_wildUsageReadingStillExports() {
        var world = World(at: day0)
        world.usage = [UsageWindow(name: "five_hour", used: 1e19, resetsAt: nil), UsageWindow(name: "seven_day", used: .nan, resetsAt: nil)]
        let report = Diagnostics.report(world, checks: [:], about: Diagnostics.About(version: "1.0", system: "macOS"))
        XCTAssertTrue(report.contains("five_hour: unknown"))
        XCTAssertTrue(report.contains("seven_day: unknown"))
    }
}
