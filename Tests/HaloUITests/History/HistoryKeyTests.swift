import Foundation
import HaloKit
import HaloUI
import XCTest

/// The History keys, through chart 12 and the History screen, as the window routes them.
@MainActor final class HistoryKeyTests: XCTestCase {
    func window() async throws -> HistoryWindow {
        let window = HistoryWindow(hub: try ArchiveHub.busyDay())
        await window.open()
        return window
    }

    func test_K25_arrowsStepOneEventOfTheList() async throws {
        let window = try await window()
        await window.pressAndSettle(HistoryKeys.stepBack)
        XCTAssertEqual(window.model.ui.time, .paused)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:31:58"))
        await window.pressAndSettle(HistoryKeys.stepBack)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:31:28"))
        await window.pressAndSettle(HistoryKeys.stepForward)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:31:58"))
        window.history.choose(filter: .needsYou)
        await window.pressAndSettle(HistoryKeys.stepBack)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:30:00"), "the arrows follow the list's filter")
        XCTAssertEqual(window.history.scene.world.at, HistoryWindow.at("14:30:00"))
    }

    func test_K26_shiftArrowsJumpBetweenWaitsAndErrors() async throws {
        let window = try await window()
        await window.pressAndSettle(HistoryKeys.previousMark)
        XCTAssertEqual(window.model.ui.time, .paused, "a jump leaves live")
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:30:41"))
        await window.pressAndSettle(HistoryKeys.previousMark)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:30:00"))
        await window.pressAndSettle(HistoryKeys.previousMark)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:29:40"))
        await window.pressAndSettle(HistoryKeys.nextMark)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:30:00"))
    }

    func test_K24_spacePlaysAndPausesAtTheChosenSpeed() async throws {
        let window = try await window()
        await window.pressAndSettle(HistoryKeys.stepBack)
        let start = window.history.playhead
        await window.pressAndSettle(HistoryKeys.play)
        XCTAssertEqual(window.model.ui.time, .playing)
        window.history.tick(1)
        await window.history.settle()
        XCTAssertEqual(window.history.playhead, start.addingTimeInterval(1))
        await window.pressAndSettle(HistoryKeys.play)
        XCTAssertEqual(window.model.ui.time, .paused)
        window.history.tick(1)
        XCTAssertEqual(window.history.playhead, start.addingTimeInterval(1), "a paused playhead stays")
    }

    func test_K24_spaceWhileLivePlaysTheRangeFromItsStartAndPlayEndsLive() async throws {
        let window = try await window()
        await window.pressAndSettle(HistoryKeys.play)
        XCTAssertEqual(window.model.ui.time, .playing)
        XCTAssertEqual(window.history.playhead, window.history.tape.axis.start)
        window.history.tick(24 * 3_600)
        await window.history.settle()
        XCTAssertEqual(window.model.ui.time, .live, "play that reaches now goes live")
    }

    func test_K27_bracketsMoveThroughOneEightAndSixtyTimes() async throws {
        let window = try await window()
        XCTAssertEqual(window.history.speed, 1)
        window.press(HistoryKeys.faster)
        XCTAssertEqual(window.history.speed, 8)
        window.press(HistoryKeys.faster)
        window.press(HistoryKeys.faster)
        XCTAssertEqual(window.history.speed, 60)
        await window.pressAndSettle(HistoryKeys.stepBack)
        await window.pressAndSettle(HistoryKeys.play)
        let start = window.history.playhead
        window.history.tick(0.5)
        XCTAssertEqual(window.history.playhead, start.addingTimeInterval(30))
        window.press(HistoryKeys.slower)
        XCTAssertEqual(window.history.speed, 8)
    }

    func test_K8_commandLReturnsToNow() async throws {
        let window = try await window()
        await window.pressAndSettle(HistoryKeys.previousMark)
        XCTAssertTrue(window.history.isReplay)
        XCTAssertFalse(window.history.scene.world.nodes.isEmpty, "the graph as it was")
        await window.pressAndSettle(UIKeys.live)
        XCTAssertEqual(window.model.ui.time, .live)
        XCTAssertTrue(window.model.ui.isHistory, "⌘L keeps History open")
        XCTAssertFalse(window.history.isReplay)
        XCTAssertEqual(window.history.playhead, HistoryWindow.at("14:50:00"))
        XCTAssertTrue(window.history.scene.world.nodes.isEmpty, "History draws no live node")
        XCTAssertEqual(window.history.stage, .sessions)
        XCTAssertEqual(window.history.caption.rest, " · Tuesday 15 Dec · now")
    }

    func test_K8_graphViewSetsTimeLive() async throws {
        let window = try await window()
        await window.pressAndSettle(HistoryKeys.stepBack)
        await window.pressAndSettle(UIKeys.graph)
        XCTAssertEqual(window.model.ui.time, .live)
        XCTAssertFalse(window.history.isReplay)
    }

    func test_historyKeysWaitWhileAnOverlayIsOpen() async throws {
        let window = try await window()
        window.press(UIKeys.search)
        window.press(HistoryKeys.faster)
        XCTAssertEqual(window.history.speed, 1)
        XCTAssertFalse(window.history.perform(.faster))
    }
}
