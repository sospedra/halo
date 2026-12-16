#if DEBUG
import AppKit
import HaloKit
import HaloUI
import XCTest

/// K1 to K30: each key, pressed through the window's router, does what the Keyboard table says.
@MainActor final class KeyTests: XCTestCase {
    func test_K1_commandKOpensSearchOverNodesAndCommands() throws {
        let bench = try KeyBench()
        XCTAssertEqual(bench.press("⌘K"), .chart)
        XCTAssertEqual(bench.model.ui.overlay, .search)
        let found = PaletteModel.search("perf", in: bench.world)
        XCTAssertEqual(found.first, .node(try bench.node("web-perf"), title: "web-perf", detail: "lantern"))
        XCTAssertTrue(PaletteModel.search("meridian", in: bench.world).allSatisfy {
            if case .node(let id, _, _) = $0 { bench.world.nodes[id]?.project.raw.hasSuffix("meridian") == true } else { false }
        })
        XCTAssertTrue(PaletteModel.search("zoom", in: bench.world).contains(.command(.zoomIn)))
        bench.press("⌘K")
        XCTAssertEqual(bench.model.ui.overlay, .none, "⌘K again closes search")
    }

    func test_K2_commandJFocusesTheSessionThatNeedsYou() throws {
        let bench = try KeyBench()
        bench.press("⌘J")
        XCTAssertEqual(bench.model.ui.focus, .node(try bench.node("auth-statechart")))
    }

    func test_K3_arrowsMoveFocusToTheNearestNode() throws {
        let bench = try KeyBench()
        let names = bench.world.nodes.values.map(\.name).sorted()
        try bench.focus(names[0])
        bench.press("→")
        XCTAssertEqual(bench.model.ui.focus, .node(try bench.node(names[1])))
        bench.press("↑")
        XCTAssertEqual(bench.model.ui.focus, .node(try bench.node(names[6])))
        bench.press("←")
        XCTAssertEqual(bench.model.ui.focus, .node(try bench.node(names[5])))
        bench.press("↓")
        XCTAssertEqual(bench.model.ui.focus, .node(try bench.node(names[0])))
    }

    func test_K4_tabFollowsPriorityAndShiftTabGoesBack() throws {
        let bench = try KeyBench()
        bench.press("⇥")
        XCTAssertEqual(bench.model.ui.focus, .node(try bench.node("auth-statechart")), "needs you comes first")
        bench.press("⇥")
        let second = bench.model.ui.focusedNode
        XCTAssertNotEqual(second, try bench.node("auth-statechart"))
        bench.press("⇧⇥")
        XCTAssertEqual(bench.model.ui.focus, .node(try bench.node("auth-statechart")))
    }

    func test_K5_commandFOpensTheProjectFilter() throws {
        let bench = try KeyBench()
        bench.press("⌘F")
        XCTAssertEqual(bench.model.ui.overlay, .filter)
        let titles = PaletteModel.projects("", in: bench.world).map(\.id)
        XCTAssertEqual(titles.count, 4)
        XCTAssertEqual(PaletteModel.projects("mer", in: bench.world), [.project(ProjectID("/Users/dev/code/meridian"), title: "meridian")])
    }

    /// While the filter shows one project, its list offers All projects first, which clears the filter.
    func test_K5_filterOffersAllProjectsWhileOneProjectShows() throws {
        let bench = try KeyBench()
        let meridian = ProjectID("/Users/dev/code/meridian")
        XCTAssertFalse(PaletteModel.projects("", in: bench.world).contains(.allProjects))
        let filtered = PaletteModel.projects("", in: bench.world, filtered: meridian)
        XCTAssertEqual(filtered.first, .allProjects)
        XCTAssertEqual(filtered.count, 5)
        XCTAssertEqual(PaletteModel.projects("all", in: bench.world, filtered: meridian), [.allProjects])
    }

    func test_K6_commandZeroFitsEverythingAgain() throws {
        let bench = try KeyBench()
        bench.model.handle(.camera)
        let fits = bench.model.ui.fits
        bench.press("⌘0")
        XCTAssertEqual(bench.model.ui.camera, .fit)
        XCTAssertEqual(bench.model.ui.fits, fits + 1)
    }

    func test_K7_commandPlusAndMinusZoom() throws {
        let bench = try KeyBench()
        bench.press("⌘+")
        XCTAssertEqual(bench.model.ui.camera, .free)
        bench.press("⌘−")
        XCTAssertEqual(bench.zooms, [1.25, 0.8])
    }

    func test_K8_commandLFollowsLiveInGraphAndReturnsToLiveInHistory() throws {
        let bench = try KeyBench()
        bench.press("⌘L")
        XCTAssertEqual(bench.model.ui.camera, .following)
        bench.press("⌘2")
        bench.model.handle(.scrub)
        XCTAssertEqual(bench.model.ui.time, .paused)
        bench.press("⌘L")
        XCTAssertEqual(bench.model.ui.time, .live)
    }

    func test_K9_commandReturnAllowsTheFocusedRequestAlsoFromTheComposer() throws {
        let bench = try KeyBench("needs-you")
        bench.model.handle(.click(NeedsYou.perf))
        bench.model.handle(.composer(true))
        XCTAssertEqual(bench.press("⌘↩", typing: true), .done)
        XCTAssertEqual(bench.sent, [.decide(NeedsYou.fetch, .allow(confirmed: false))])
    }

    func test_K10_optionCommandReturnAlwaysAllows() throws {
        let bench = try KeyBench("needs-you")
        bench.model.handle(.click(NeedsYou.auth))
        bench.press("⌥⌘↩")
        XCTAssertEqual(bench.sent, [.decide(NeedsYou.risky, .allowAlways)])
    }

    func test_K11_commandDeleteDenies() throws {
        let bench = try KeyBench("needs-you")
        bench.model.handle(.click(NeedsYou.auth))
        bench.press("⌘⌫")
        XCTAssertEqual(bench.sent, [.decide(NeedsYou.risky, .deny(message: nil, stop: false))])
    }

    func test_K12_commandROpensChatWithTheComposer() throws {
        let bench = try KeyBench()
        let webPerf = try bench.focus("web-perf")
        XCTAssertEqual(bench.press("⌘R"), .inspector)
        XCTAssertEqual(bench.inspector.current, webPerf)
        XCTAssertEqual(bench.inspector.tab, .chat)
        XCTAssertTrue(bench.inspector.composing)
    }

    func test_K13_atReferencesTheFocusedNodeAndTypesInATextField() throws {
        let bench = try KeyBench()
        let haloCore = try bench.node("halo-core")
        bench.inspector.open(haloCore)
        try bench.focus("web-perf")
        XCTAssertEqual(bench.press("@", typing: true), .unused, "a text field types its own @")
        XCTAssertEqual(bench.press("@"), .inspector)
        XCTAssertEqual(bench.inspector.composer(of: haloCore).text, "@web-perf ")
    }

    func test_K14_commandPeriodFocusesTheSessionsTerminal() async throws {
        let bench = try KeyBench()
        let webPerf = try bench.focus("web-perf")
        bench.press("⌘.")
        await bench.inspector.settle()
        XCTAssertEqual(bench.hub.intents, [.focusTerminal(webPerf)])
    }

    func test_K15_shiftCommandCCopiesTheNameOrThePath() throws {
        let bench = try KeyBench()
        try bench.focus("tech-spec.md")
        bench.press("⇧⌘C")
        try bench.focus("next dev")
        bench.press("⇧⌘C")
        try bench.focus("web-perf")
        bench.press("⇧⌘C")
        XCTAssertEqual(bench.copied, ["/Users/dev/code/halo/docs/tech-spec.md", "/Users/dev/code/lantern", "web-perf"])
        let shifted = try XCTUnwrap(keyEvent("C", code: 8, [.shift, .command]).flatMap(KeyChord.init(event:)))
        let plain = try XCTUnwrap(keyEvent("c", code: 8, .command).flatMap(KeyChord.init(event:)))
        XCTAssertEqual(shifted.text, "⇧⌘C")
        XCTAssertEqual(bench.router.press(plain), .unused, "⌘C stays the system's Copy")
    }

    func test_K16_spaceOpensQuickLookOnTheFocusedNodeInGraph() throws {
        let bench = try KeyBench()
        try bench.focus("tech-spec.md")
        bench.press("Space")
        XCTAssertEqual(bench.model.ui.overlay, .quickLook)
        bench.press("Space")
        XCTAssertEqual(bench.model.ui.overlay, .none)
        XCTAssertEqual(bench.press("Space", typing: true), .unused)
    }

    func test_K17_returnOpensTheFocusedNodeInTheInspector() throws {
        let bench = try KeyBench()
        let webPerf = try bench.focus("web-perf")
        bench.press("↩")
        XCTAssertEqual(bench.model.ui.inspected, webPerf)
    }

    func test_K18_commandIShowsAndHidesTheInspector() throws {
        let bench = try KeyBench()
        let webPerf = try bench.focus("web-perf")
        bench.press("⌘I")
        XCTAssertEqual(bench.model.ui.inspected, webPerf)
        bench.press("⌘I")
        XCTAssertNil(bench.model.ui.inspected)
    }

    func test_K19_escapeClosesOneThingPerPress() throws {
        let bench = try KeyBench()
        let webPerf = try bench.node("web-perf")
        bench.model.handle(.click(webPerf))
        bench.press("⌘/")
        bench.press("esc")
        XCTAssertEqual(bench.model.ui.overlay, .none)
        XCTAssertEqual(bench.model.ui.inspected, webPerf)
        bench.press("esc")
        XCTAssertNil(bench.model.ui.inspected)
        XCTAssertEqual(bench.model.ui.focus, .node(webPerf))
        bench.press("esc")
        XCTAssertEqual(bench.model.ui.focus, .none)
    }

    func test_K20_commandOneReturnsToTheLiveGraph() throws {
        let bench = try KeyBench()
        bench.press("⌘2")
        bench.model.handle(.scrub)
        bench.press("⌘1")
        XCTAssertFalse(bench.model.ui.isHistory)
        XCTAssertEqual(bench.model.ui.time, .live)
    }

    func test_K21_commandTwoOpensHistory() throws {
        let bench = try KeyBench()
        bench.press("⌘2")
        XCTAssertTrue(bench.model.ui.isHistory)
        XCTAssertEqual(bench.router.view, .history)
    }

    func test_K22_commandSlashOpensTheSheetWithEveryRow() throws {
        let bench = try KeyBench()
        bench.press("⌘/")
        XCTAssertEqual(bench.model.ui.overlay, .shortcuts)
        let groups = ShortcutSheetModel.groups(bench.store.keyMap)
        XCTAssertEqual(groups.map(\.group), [.navigate, .act, .view, .history, .anyApp])
        let view = (16...23).map { "K\($0)" } + ["K30"]
        XCTAssertEqual(groups.flatMap(\.rows).map(\.id), (1...15).map { "K\($0)" } + view + (24...29).map { "K\($0)" })
        XCTAssertEqual(ShortcutSheetModel.groups(bench.store.keyMap, query: "zoom").flatMap(\.rows).map(\.id), ["K7"])
        XCTAssertEqual(ShortcutSheetModel.groups(bench.store.keyMap, query: "⌘L").flatMap(\.rows).map(\.id), ["K8"])
    }

    func test_K23_commandCommaOpensSettings() throws {
        let bench = try KeyBench()
        XCTAssertEqual(bench.press("⌘,"), .done)
        XCTAssertEqual(bench.settingsOpened, 1)
    }

    func test_K24_spaceInHistoryPlaysAndPauses() throws {
        let bench = try KeyBench()
        try bench.focus("tech-spec.md")
        bench.press("⌘2")
        bench.model.handle(.scrub)
        bench.press("Space")
        XCTAssertEqual(bench.model.ui.time, .playing)
        XCTAssertEqual(bench.model.ui.overlay, .none, "Space in History is not Quick Look")
        bench.press("Space")
        XCTAssertEqual(bench.model.ui.time, .paused)
        XCTAssertEqual(bench.history, [.play, .play])
    }

    func test_K25_arrowsInHistoryStepOneEvent() throws {
        let bench = try KeyBench()
        bench.press("⌘2")
        bench.press("←")
        XCTAssertEqual(bench.model.ui.time, .paused)
        bench.press("→")
        XCTAssertEqual(bench.history, [.stepBack, .stepForward])
    }

    func test_K26_shiftArrowsInHistoryJumpToTheNextWaitOrError() throws {
        let bench = try KeyBench()
        XCTAssertEqual(bench.press("⇧←"), .unused, "History only")
        bench.press("⌘2")
        bench.press("⇧←")
        bench.press("⇧→")
        XCTAssertEqual(bench.history, [.previousMark, .nextMark])
    }

    func test_K27_bracketsInHistoryChangeTheSpeed() throws {
        let bench = try KeyBench()
        bench.press("⌘2")
        bench.press("[")
        bench.press("]")
        XCTAssertEqual(bench.press("]", typing: true), .unused, "brackets type in a text field")
        XCTAssertEqual(bench.history, [.slower, .faster])
    }

    func test_K28_optionCommandHIsAKeyOfAnyApp() throws {
        let bench = try KeyBench()
        let shortcut = try XCTUnwrap(GlobalKeys.shortcut(bench.store.keyMap.chord(.showHalo)))
        XCTAssertEqual(shortcut.carbonKeyCode, 4, "the H key")
        XCTAssertEqual(shortcut.modifiers, [.option, .command])
        XCTAssertEqual(bench.press("⌥⌘H"), .unused, "KeyboardShortcuts takes it before the window")
        bench.router.run(.showHalo)
        XCTAssertEqual(bench.anyApp, [.showHalo])
    }

    func test_K29_optionCommandJShowsTheNewestRequestReadyForTheKeys() throws {
        let bench = try KeyBench("needs-you")
        let panel = RequestPanel(board: bench.board, windowed: false)
        panel.keyMap = { bench.store.keyMap }
        XCTAssertEqual(GlobalKeys.shortcut(bench.store.keyMap.chord(.newestRequest))?.carbonKeyCode, 38, "the J key")
        panel.showNewest()
        XCTAssertEqual(panel.shown, NeedsYou.fetch, "web-perf asked last")
        XCTAssertEqual(panel.row?.node, NeedsYou.perf)
        XCTAssertTrue(panel.press(try XCTUnwrap(KeyChord("⌘↩"))))
        XCTAssertEqual(bench.sent, [.decide(NeedsYou.fetch, .allow(confirmed: false))])
        XCTAssertNil(panel.shown)
        panel.showNewest()
        XCTAssertTrue(panel.press(try XCTUnwrap(KeyChord("esc"))))
        XCTAssertNil(panel.shown)
    }
}
#endif
