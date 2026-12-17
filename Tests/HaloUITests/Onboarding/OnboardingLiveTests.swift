import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// The onboarding in a window, over a hub that reduces each intent as the runtime does.
@MainActor final class OnboardingLiveTests: XCTestCase {
    typealias Worlds = OnboardingWorlds

    static let size = CGSize(width: 900, height: 700)

    private func screen(_ rig: LiveRig, step: Int) async throws -> ScreenAudit {
        rig.guide.open(at: step)
        await rig.guide.refreshSteps()
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: Self.size))
        return ScreenAudit("onboarding \(step)", backdrop: Backdrop(size: Self.size, sky: sky), content: OnboardingLayer(guide: rig.guide))
    }

    private func settle(until shows: () async -> Bool) async { await ScreenAudit.settle(until: shows) }

    /// The first scan runs: Core stores each choice at once, and its patch reaches the window late.
    /// A switch of step 3, the Who notifies choice and a switch of step 2 each show the stored value before that.
    func test_storedSettingRedrawsItsSwitch() async throws {
        let rig = await LiveRig(Worlds.fresh(try Scenes.world("busy")), listed: Worlds.listed)
        defer { rig.stop() }
        let permissions = try await screen(rig, step: OnboardingFlow.permissions)
        rig.hub.hold()

        let login = try XCTUnwrap(permissions.control("AXCheckBox", "Open at login"))
        XCTAssertEqual(login.value, "1")
        XCTAssertTrue(login.press())
        await settle { await rig.hub.world().settings[ShellSettings.openAtLogin] == .bool(false) }
        await settle { permissions.control("AXCheckBox", "Open at login")?.value == "0" }
        XCTAssertEqual(permissions.control("AXCheckBox", "Open at login")?.value, "0", "the switch shows the stored value")

        let halo = try XCTUnwrap(permissions.control("AXButton", "Halo"))
        XCTAssertFalse(halo.isSelected)
        XCTAssertTrue(halo.press())
        await settle { await rig.hub.world().settings["notifications.owner"] == .text("halo") }
        await settle { permissions.control("AXButton", "Halo")?.isSelected == true }
        XCTAssertEqual(permissions.control("AXButton", "Halo")?.isSelected, true, "the choice shows the stored owner")

        let connect = try await screen(rig, step: OnboardingFlow.connect)
        let hooks = try XCTUnwrap(connect.control("AXCheckBox", "Hooks"))
        XCTAssertEqual(hooks.value, "1")
        XCTAssertTrue(hooks.press())
        await settle { await rig.hub.world().settings["setup.\(Worlds.hooks)"] == .bool(false) }
        await settle { connect.control("AXCheckBox", "Hooks")?.value == "0" }
        XCTAssertEqual(connect.control("AXCheckBox", "Hooks")?.value, "0", "the switch of step 2 shows the stored choice")

        rig.hub.release()
        await settle { rig.model.world.setup[Worlds.hooks] == "declined" }
        XCTAssertEqual(rig.model.world.setup[Worlds.hooks], "declined", "the patches arrived")
        XCTAssertEqual(connect.control("AXCheckBox", "Hooks")?.value, "0")
        XCTAssertEqual(rig.model.world.settings[ShellSettings.openAtLogin], .bool(false))
        XCTAssertEqual(rig.model.world.settings["notifications.owner"], .text("halo"))
    }

    /// Steps 4, 5 and 6: a click on an option stores it at once, under the key Settings uses, and shows it picked.
    func test_lessonStepsStoreTheirChoices() async throws {
        let rig = await LiveRig(try Scenes.world("busy"))
        defer { rig.stop() }
        let lessons: [(Int, [(key: String, title: String, options: [(String, String)], fallback: String?)])] = [
            (OnboardingFlow.readSession, [
                ("appearance.names", "Names", [("straight", "Straight"), ("curved", "Curved")], "straight"),
                ("appearance.details", "Details", [("hover", "On hover"), ("always", "Always")], "hover"),
                ("appearance.motion", "Motion", [("still", "Still"), ("lively", "Lively")], "still"),
            ]),
            (OnboardingFlow.readSky, [
                ("sessions.processes", "Show processes", [("listening", "Only those that listen"), ("all", "All"), ("none", "None")], "listening"),
                ("sessions.artifacts", "Show files", [("documents", "Documents"), ("all", "All"), ("none", "None")], "documents"),
                ("sessions.dormantFor", "Show old sessions", [("never", "Never"), ("24h", "For 24 hours")], "never"),
            ]),
            (OnboardingFlow.keys, [("notifications.owner", "Who notifies", [("halo", "Halo"), ("agent", "Claude Code")], nil)]),
        ]
        for (step, choices) in lessons {
            let screen = try await screen(rig, step: step)
            XCTAssertEqual(LessonChoices.of(step: step).map(\.key), choices.map(\.key))
            for choice in choices {
                let picked = choice.options.filter { screen.segment(choice.title, $0.1)?.isSelected == true }.map(\.0)
                XCTAssertEqual(picked, choice.fallback.map { [$0] } ?? [], "\(choice.key) shows its default before the first pick")
                for (value, title) in choice.options.reversed() {
                    let segment = try XCTUnwrap(screen.segment(choice.title, title), "\(choice.title): \(title)")
                    XCTAssertTrue(segment.press())
                    await settle { await rig.hub.world().settings[choice.key] == .text(value) }
                    let stored = await rig.hub.world().settings[choice.key]
                    XCTAssertEqual(stored, .text(value), "\(choice.key) is stored at the click")
                    await settle { screen.segment(choice.title, title)?.isSelected == true }
                    XCTAssertEqual(screen.segment(choice.title, title)?.isSelected, true, "\(title) shows as picked")
                }
            }
            XCTAssertEqual(rig.guide.step, step, "no choice waits for Continue")
        }
    }

    /// The pictures of the lessons follow the choices: the session of step 4, and the shapes of step 5.
    func test_lessonSpecimensFollowTheChoices() async throws {
        let rig = await LiveRig(try Scenes.world("busy"))
        defer { rig.stop() }
        rig.hub.hold()
        let session = try await screen(rig, step: OnboardingFlow.readSession)
        let specimen = { session.elements.first { $0.name.hasPrefix("A session named web-perf") }?.value }
        XCTAssertEqual(specimen(), "The name is straight. Tasks, lines changed and cost show on hover. It stays still")
        for title in ["Curved", "Always", "Lively"] {
            XCTAssertTrue(try XCTUnwrap(session.elements.first { $0.role == "AXButton" && $0.name == title }).press())
        }
        let followed = "The name curves under the ring. Tasks, lines changed and cost always show. It drifts"
        await settle { specimen() == followed }
        XCTAssertEqual(specimen(), followed, "the session follows before any patch arrives")
        XCTAssertTrue(try XCTUnwrap(session.segment("Names", "Straight")).press())
        XCTAssertFalse(rig.scene.options.curvedNames, "the graph behind the sheet draws the choice before its patch arrives")
        XCTAssertTrue(try XCTUnwrap(session.segment("Names", "Curved")).press())
        XCTAssertTrue(rig.scene.options.curvedNames)

        let sky = try await screen(rig, step: OnboardingFlow.readSky)
        let card = { (title: String) in sky.elements.first { $0.name.hasPrefix(title + ",") }?.name }
        XCTAssertEqual(card("Process"), "Process, Hidden on the graph")
        XCTAssertEqual(card("Dev server"), "Dev server, A process that listens on a port")
        XCTAssertTrue(try XCTUnwrap(sky.segment("Show processes", "All")).press())
        await settle { card("Process") == "Process, A command it runs" }
        XCTAssertEqual(card("Process"), "Process, A command it runs")
        XCTAssertTrue(try XCTUnwrap(sky.segment("Show processes", "None")).press())
        XCTAssertTrue(try XCTUnwrap(sky.segment("Show files", "None")).press())
        await settle { card("File") == "File, Hidden on the graph" }
        XCTAssertEqual([card("Process"), card("Dev server"), card("File")], Array(repeating: nil, count: 0) + [
            "Process, Hidden on the graph", "Dev server, Hidden on the graph", "File, Hidden on the graph",
        ])
        let old = { sky.elements.first { $0.name == "An old session" }?.value }
        XCTAssertEqual(old(), "Hidden on the graph")
        XCTAssertTrue(try XCTUnwrap(sky.segment("Show old sessions", "For 24 hours")).press())
        await settle { old() == "An outline on the graph" }
        XCTAssertEqual(old(), "An outline on the graph")
    }

    /// A step chart 13 holds declined turns on at the click, before chart 13 follows.
    func test_aDeclinedStepTurnsOnBeforeChart13Follows() async throws {
        var world = Worlds.fresh(try Scenes.world("busy"))
        world.setup[Worlds.hooks] = "declined"
        world.settings["setup.\(Worlds.hooks)"] = .bool(false)
        let rig = await LiveRig(world, listed: Worlds.listed)
        defer { rig.stop() }
        let connect = try await screen(rig, step: OnboardingFlow.connect)
        rig.hub.hold()
        let hooks = try XCTUnwrap(connect.control("AXCheckBox", "Hooks"))
        XCTAssertEqual(hooks.value, "0")
        XCTAssertTrue(hooks.press())
        await settle { connect.control("AXCheckBox", "Hooks")?.value == "1" }
        XCTAssertEqual(connect.control("AXCheckBox", "Hooks")?.value, "1")
        XCTAssertEqual(rig.model.world.setup[Worlds.hooks], "declined", "chart 13 has not followed yet")
        let status = try XCTUnwrap(connect.control("AXCheckBox", "Status line"))
        XCTAssertTrue(status.press())
        XCTAssertTrue(status.press())
        await settle { await rig.hub.world().setup[Worlds.statusLine] == "applying" }
        XCTAssertEqual(rig.model.world.settings["setup.\(Worlds.statusLine)"], .bool(true))
        XCTAssertEqual(rig.model.world.setup[Worlds.statusLine], "missing")
        XCTAssertTrue(SetupRows.removed(rig.model).isEmpty, "a step switched on here was not removed by hand")
        rig.hub.release()
        await settle { rig.model.world.setup[Worlds.hooks] == "applying" }
        XCTAssertEqual(connect.control("AXCheckBox", "Hooks")?.value, "1")
    }

    /// Two choices of one setting while their patches wait: the patch of the first never shows its value again.
    func test_anOlderPatchNeverShowsTheOldChoiceAgain() async throws {
        let rig = await LiveRig(try Scenes.world("busy"))
        defer { rig.stop() }
        let owner = "notifications.owner"
        var applied = 0
        rig.feed.onPatch = { _ in applied += 1 }
        rig.hub.hold()
        for value in ["halo", "agent"] {
            rig.guide.set(owner, .text(value))
            await settle { await rig.hub.world().settings[owner] == .text(value) }
        }
        XCTAssertEqual(rig.model.world.settings[owner], .text("agent"))
        XCTAssertEqual(rig.scene.world.settings[owner], .text("agent"), "the graph takes the choice at once too")
        XCTAssertTrue(rig.hub.releaseNext())
        await settle { applied == 1 }
        XCTAssertEqual(rig.model.world.settings[owner], .text("agent"), "the patch of the first choice is older than the second")
        XCTAssertEqual(rig.scene.world.settings[owner], .text("agent"))
        XCTAssertTrue(rig.hub.releaseNext())
        await settle { applied == 2 }
        XCTAssertEqual(rig.model.world.settings[owner], .text("agent"))
        XCTAssertEqual(rig.scene.world.settings[owner], .text("agent"))

        var later = WorldPatch(at: rig.model.world.at)
        later.settings = [owner: .text("halo")]
        rig.model.apply(later)
        XCTAssertEqual(rig.model.world.settings[owner], .text("halo"), "once confirmed, a later patch from another surface shows")
    }

    /// A hub that refuses a setting stores nothing, so the window shows the stored value again.
    func test_aRefusedSettingShowsTheStoredValueAgain() async throws {
        var world = try Scenes.world("busy")
        world.settings[ShellSettings.menuBarIcon] = .bool(true)
        let rig = await LiveRig(world)
        defer { rig.stop() }
        rig.hub.refuse("Halo is not running")
        rig.guide.set(ShellSettings.menuBarIcon, .bool(false))
        XCTAssertFalse(rig.model.flag(ShellSettings.menuBarIcon), "the choice shows at once")
        await settle { rig.model.flag(ShellSettings.menuBarIcon) }
        XCTAssertTrue(rig.model.flag(ShellSettings.menuBarIcon))
        XCTAssertEqual(rig.scene.world.settings[ShellSettings.menuBarIcon], .bool(true), "the graph goes back too")
        rig.guide.set("notifications.owner", .text("halo"))
        await settle { rig.model.world.settings["notifications.owner"] == nil }
        XCTAssertNil(rig.model.world.settings["notifications.owner"], "a setting Core never held is gone again")
    }
}
