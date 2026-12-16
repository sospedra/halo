import HaloKit
import HaloUI
import XCTest

/// R19: the onboarding asks for each permission, teaches how to read the graph and covers the first scan.
@MainActor final class OnboardingTests: XCTestCase {
    typealias Worlds = OnboardingWorlds

    func test_R19_onboardingRunsSevenStepsAndResumes() async throws {
        let rig = GuideRig(Worlds.fresh(try Scenes.world("busy")))
        rig.listed = Worlds.listed
        rig.guide.openAtLaunch()
        await rig.guide.refreshSteps()
        var seen = [rig.guide.step]
        while rig.guide.step != nil, seen.count < 10 {
            rig.guide.primary()
            seen.append(rig.guide.step)
        }
        XCTAssertEqual(seen, [1, 2, 3, 4, 5, 6, 7, nil])
        XCTAssertEqual(rig.storedSteps, [1, 2, 3, 4, 5, 6, 7, 0])
        XCTAssertEqual(rig.switches, ["setup.\(Worlds.hooks)=true", "setup.\(Worlds.statusLine)=true"])

        var stopped = try Scenes.world("busy")
        stopped.settings[OnboardingFlow.stepKey] = .number(4)
        let resumed = GuideRig(stopped)
        resumed.guide.openAtLaunch()
        XCTAssertEqual(resumed.guide.step, 4)
        resumed.guide.secondary()
        XCTAssertEqual(resumed.guide.step, 3)
        XCTAssertEqual(resumed.storedSteps, [3])

        var ended = try Scenes.world("busy")
        ended.settings[OnboardingFlow.stepKey] = .number(Double(OnboardingFlow.ended))
        let later = GuideRig(ended)
        later.guide.openAtLaunch()
        XCTAssertNil(later.guide.step)
        later.guide.openFromHelp()
        XCTAssertEqual(later.guide.step, 1)
    }

    func test_R19_notNowDeclinesEveryStepNotChosenYet() async throws {
        let rig = GuideRig(Worlds.fresh(try Scenes.world("busy")))
        rig.listed = Worlds.listed
        rig.guide.open(at: OnboardingFlow.connect)
        await rig.guide.refreshSteps()
        rig.guide.secondary()
        XCTAssertEqual(rig.switches, ["setup.\(Worlds.hooks)=false", "setup.\(Worlds.statusLine)=false"])
        XCTAssertEqual(rig.guide.step, OnboardingFlow.permissions)
    }

    func test_R19_eachSwitchAndChoiceSendsItsIntentAtOnce() async throws {
        let rig = GuideRig(Worlds.fresh(try Scenes.world("busy")))
        rig.listed = Worlds.listed
        rig.guide.open(at: OnboardingFlow.connect)
        await rig.guide.refreshSteps()
        let hooks = try XCTUnwrap(rig.guide.rows.first { $0.id == Worlds.hooks })
        XCTAssertTrue(hooks.isOn)
        XCTAssertNotNil(hooks.change)
        rig.guide.set(hooks, on: false)
        XCTAssertEqual(rig.switches, ["setup.\(Worlds.hooks)=false"])
        rig.guide.set(ShellSettings.openAtLogin, .bool(false))
        rig.guide.set("notifications.owner", .text("halo"))
        XCTAssertEqual(Array(rig.sent.suffix(2)), [
            .set(Setting(key: ShellSettings.openAtLogin, value: .bool(false))),
            .set(Setting(key: "notifications.owner", value: .text("halo"))),
        ])
        await rig.guide.ask(.notifications)
        XCTAssertEqual(rig.guide.grants[.notifications], .allowed)
    }

    func test_R19_switchFollowsChart13() throws {
        var world = Worlds.fresh(try Scenes.world("busy"))
        world.setup[Worlds.hooks] = "failed"
        world.setupReasons[Worlds.hooks] = "settings.json is read-only"
        world.settings["setup.\(Worlds.hooks)"] = .bool(true)
        world.setup[Worlds.statusLine] = "applied"
        let rows = SetupRows.make(world, listed: [:])
        let hooks = try XCTUnwrap(rows.first { $0.id == Worlds.hooks })
        let status = try XCTUnwrap(rows.first { $0.id == Worlds.statusLine })
        XCTAssertFalse(hooks.isOn)
        XCTAssertEqual(hooks.reason, "settings.json is read-only")
        XCTAssertFalse(hooks.awaitsChoice)
        XCTAssertTrue(status.isOn)
        XCTAssertTrue(status.isEnabled)
    }

    func test_R19_readyCountsSessionsThatStartedBeforeTheHooks() throws {
        let busy = try Scenes.world("busy")
        let rig = GuideRig(Worlds.outlines(busy, live: ["auth-statechart", "migrations"]))
        var patch = WorldPatch(at: busy.at)
        patch.setup = [Worlds.hooks: "applied"]
        rig.guide.observe(patch)
        rig.model.show(busy)
        let sky = rig.guide.sky
        XCTAssertEqual(sky.readOnly.count, 2)
        XCTAssertEqual(sky.live, 8)
        XCTAssertEqual(sky.processes, 3)
        rig.guide.open(at: OnboardingFlow.last)
        rig.guide.showReadOnly()
        XCTAssertNil(rig.guide.step)
        XCTAssertEqual(Set(rig.shown.compactMap { busy.nodes[$0]?.name }), ["auth-statechart", "migrations"])

        var hookless = busy
        hookless.providers = [ProviderID("claude-code"): "hookless"]
        XCTAssertEqual(SkyCount(hookless, looks: ChartLooks(), beforeHooks: []).readOnly.count, 8)
    }

    func test_R19_statusLineNamesTheWorkBehindTheSheet() throws {
        var world = try Scenes.world("busy")
        let looks = ChartLooks()
        world.providers = [:]
        XCTAssertEqual(OnboardingWork.line(1, SkyCount(world, looks: looks, beforeHooks: []), hooks: nil).text, "Looking for Claude Code")
        world.providers = [ProviderID("claude-code"): "hooked"]
        let booting = SkyCount(world, looks: looks, beforeHooks: [])
        XCTAssertEqual(OnboardingWork.line(3, booting, hooks: .applied), WorkLine(text: "Hooks installed · 9 sessions read · 8 live", done: false))
        world.core = "live"
        let live = SkyCount(world, looks: looks, beforeHooks: [])
        XCTAssertEqual(OnboardingWork.line(7, live, hooks: .applied), WorkLine(text: "Setup complete", done: true))
    }
}
