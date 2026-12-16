import HaloKit
import XCTest

/// The Namer, as a table: hints in, name out.
final class NamerTests: XCTestCase {
    func test_namerTakesTheFirstHintThatExists() {
        let rows: [(NameHints, String)] = [
            (NameHints(chosen: "auth", agent: "auth-flow", title: "auth-statechart", prompt: "model the flow", folder: "lantern"), "auth"),
            (NameHints(agent: "auth-flow", title: "auth-statechart", prompt: "model the flow"), "auth-flow"),
            (NameHints(title: "halo-core", prompt: "build the gauge", folder: "halo"), "halo-core"),
            (NameHints(prompt: "build the gauge for the usage capsule", folder: "halo"), "build-gauge-usage"),
            (NameHints(prompt: "Fix it!", folder: "halo"), "fix"),
            (NameHints(prompt: "the a an", folder: "/Users/dev/code/meridian"), "meridian"),
            (NameHints(folder: "lantern"), "lantern"),
            (NameHints(chosen: "  web   perf\n"), "web perf"),
            (NameHints(), "session"),
        ]
        for (hints, name) in rows { XCTAssertEqual(Namer.name(hints), name, "\(hints)") }
    }

    func test_namerKeepsNamesUniqueInAProject() {
        let hints = NameHints(title: "web-perf")
        XCTAssertEqual(Namer.name(hints, taken: ["web-perf"]), "web-perf-2")
        XCTAssertEqual(Namer.name(hints, taken: ["web-perf", "web-perf-2"]), "web-perf-3")
        XCTAssertEqual(Namer.name(hints, taken: ["other"]), "web-perf")
    }

    func test_slugTakesUpToThreeWords() {
        XCTAssertEqual(Namer.slug("cut LCP under 2 s on the product page"), "cut-lcp-under")
        XCTAssertEqual(Namer.slug("digest the support inbox"), "digest-support-inbox")
        XCTAssertNil(Namer.slug("..."))
    }
}
