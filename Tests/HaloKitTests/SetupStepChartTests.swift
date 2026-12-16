import HaloKit
import XCTest

/// Chart 13. Rows 1 to 6. Row 7 waits for an event that lists a step (see the WP report).
final class SetupStepChartTests: XCTestCase {
    let chart = Charts.setupStep
    let instance = "claude-code/hooks"

    func world(on: Bool?) -> World {
        var world = World(at: Kit.t0)
        if let on { world.settings[Setup.key(Kit.claude, "hooks")] = .bool(on) }
        return world
    }

    func flip(_ on: Bool) -> Event { Kit.intent(.set(Setting(key: Setup.key(Kit.claude, "hooks"), value: .bool(on)))) }

    func run(_ event: Event, from state: StatePath, on: Bool? = nil) -> StatePath {
        Kit.step(chart, instance, from: state, in: world(on: on), event).state
    }

    // Row 1: (none) | a provider lists the step | missing
    func test_firstSightOfAStepIsMissing() {
        XCTAssertEqual(run(flip(true), from: ""), "missing")
    }

    // Row 2: missing, declined, failed | intent set(setup step on) | applying
    func test_switchOnFromMissingApplies() {
        XCTAssertEqual(run(flip(true), from: "missing", on: true), "applying")
    }

    func test_switchOnFromDeclinedApplies() {
        XCTAssertEqual(run(flip(true), from: "declined", on: true), "applying")
    }

    func test_switchOnFromFailedRetries() {
        XCTAssertEqual(run(flip(true), from: "failed", on: true), "applying")
    }

    // Row 3: applying | lifecycle(.setupApplied) | applied
    func test_appliedStep() {
        let applied = Kit.event(.lifecycle(.setupApplied(step: "hooks")))
        XCTAssertEqual(run(applied, from: "applying", on: true), "applied")
        let other = Kit.event(.lifecycle(.setupApplied(step: "statusLine")))
        XCTAssertEqual(run(other, from: "applying", on: true), "applying")
    }

    // Row 4: applying | lifecycle(.setupFailed) | failed
    func test_failedStepShowsRetry() {
        XCTAssertEqual(run(Kit.event(.lifecycle(.setupFailed(step: "hooks", reason: "read-only"))), from: "applying", on: true), "failed")
    }

    // Row 5: missing | intent set(setup step off) | declined
    func test_switchOffWhileMissingDeclines() {
        XCTAssertEqual(run(flip(false), from: "missing", on: false), "declined")
    }

    // Row 6: applied | intent set(setup step off) | applying, then missing once the revert applies
    func test_switchOffRevertsTheStep() {
        XCTAssertEqual(run(flip(false), from: "applied", on: false), "applying")
        XCTAssertEqual(run(Kit.event(.lifecycle(.setupApplied(step: "hooks"))), from: "applying", on: false), "missing")
    }
}
