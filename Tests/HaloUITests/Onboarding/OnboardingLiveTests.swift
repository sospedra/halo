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

    /// Lets the main actor run its tasks until the screen shows what it must. A busy machine gets a few seconds.
    private func settle(until shows: () async -> Bool) async {
        let end = ContinuousClock.now + .seconds(ScreenAudit.patience)
        while await !shows(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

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
        XCTAssertTrue(rig.hub.releaseNext())
        await settle { applied == 1 }
        XCTAssertEqual(rig.model.world.settings[owner], .text("agent"), "the patch of the first choice is older than the second")
        XCTAssertTrue(rig.hub.releaseNext())
        await settle { applied == 2 }
        XCTAssertEqual(rig.model.world.settings[owner], .text("agent"))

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
        rig.guide.set("notifications.owner", .text("halo"))
        await settle { rig.model.world.settings["notifications.owner"] == nil }
        XCTAssertNil(rig.model.world.settings["notifications.owner"], "a setting Core never held is gone again")
    }
}

extension ScreenAudit {
    /// The element of a role that reads this name.
    func control(_ role: String, _ name: String) -> AXItem? {
        elements.first { $0.role == role && $0.name == name }
    }
}
