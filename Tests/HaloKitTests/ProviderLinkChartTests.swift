import HaloKit
import XCTest

/// Chart 9, row for row: from any state, providerChanged moves to the state it names.
final class ProviderLinkChartTests: XCTestCase {
    let chart = Charts.providerLink
    let states = ["absent", "hookless", "hooked"]

    func run(_ link: StatePath, from state: StatePath) -> StatePath {
        Kit.step(chart, Kit.claude.raw, from: state, in: World(at: Kit.t0), Kit.event(.providerChanged(link), NodeID("halo/core"))).state
    }

    // Row 1: any | providerChanged(absent) | absent
    func test_absentAgentShowsTheEmptyState() {
        for from in states { XCTAssertEqual(run("absent", from: from), "absent", from) }
    }

    // Row 2: any | providerChanged(hookless) | hookless
    func test_hooklessLinkIsReadOnly() {
        for from in states { XCTAssertEqual(run("hookless", from: from), "hookless", from) }
    }

    // Row 3: any | providerChanged(hooked) | hooked
    func test_hookedLinkRemovesTheBanner() {
        for from in states { XCTAssertEqual(run("hooked", from: from), "hooked", from) }
        XCTAssertEqual(run("sideways", from: "hooked"), "hooked")
    }
}
