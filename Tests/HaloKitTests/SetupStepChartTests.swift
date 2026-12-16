import HaloKit
import XCTest

/// Chart 13, row for row.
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

    func listed(_ step: String = "hooks") -> Event { Kit.event(.lifecycle(.setupListed(step: step)), provider: Kit.claude) }

    // Row 1: (none) | a provider lists the step in setupSteps() | missing
    func test_listedStepStartsMissing() {
        XCTAssertEqual(run(listed(), from: ""), "missing")
        XCTAssertEqual(run(listed(), from: "missing"), "missing")
        XCTAssertEqual(run(listed(), from: "declined"), "declined", "Halo does not ask again")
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

    // Row 7: applied | the provider lists the step again | missing. Someone removed the change by hand
    func test_appliedStepListedAgainIsMissing() {
        XCTAssertEqual(run(listed(), from: "applied", on: true), "missing")
        XCTAssertEqual(run(listed("statusLine"), from: "applied", on: true), "applied")
    }

    func test_failureReasonIsKept() {
        let failed = Kit.event(.lifecycle(.setupFailed(step: "hooks", reason: "settings.json is read-only")))
        let result = Kit.step(chart, instance, from: "applying", in: world(on: true), failed)
        XCTAssertEqual(result.world.setupReasons[instance], "settings.json is read-only")
    }

    // Row 6: applied | intent set(setup step off) | applying, then missing once the revert applies
    func test_switchOffRevertsTheStep() {
        XCTAssertEqual(run(flip(false), from: "applied", on: false), "applying")
        XCTAssertEqual(run(Kit.event(.lifecycle(.setupApplied(step: "hooks"))), from: "applying", on: false), "missing")
    }
}
