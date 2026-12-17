import HaloKit
import HaloUI
import SwiftUI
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

    /// macOS denied notifications: the row offers the Notifications pane of System Settings,
    /// and reads the answer again when the person comes back.
    func test_deniedNotificationsOfferSystemSettings() async throws {
        let rig = GuideRig(try Scenes.world("busy"))
        rig.grant = .denied
        let screen = try await rig.screen(OnboardingFlow.permissions)
        XCTAssertNil(screen.control("AXButton", "Open System Settings"), "nothing is denied before the person asks")
        XCTAssertTrue(try XCTUnwrap(screen.control("AXButton", "Allow…")).press())
        await ScreenAudit.settle { screen.control("AXButton", "Open System Settings") != nil }
        let open = try XCTUnwrap(screen.control("AXButton", "Open System Settings"))
        XCTAssertNil(screen.control("AXButton", "Allow…"))
        XCTAssertTrue(open.press())
        XCTAssertEqual(rig.opened, [.notifications])
        XCTAssertEqual(
            SystemSettings.pane(of: .notifications, bundle: "com.example.halo")?.absoluteString,
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.halo"
        )

        rig.held = .allowed
        await rig.guide.readAnswers()
        await ScreenAudit.settle { screen.control("AXButton", "Open System Settings") == nil }
        XCTAssertNil(screen.control("AXButton", "Open System Settings"))
        XCTAssertTrue(screen.elements.contains { $0.name == "Allowed" })
        XCTAssertEqual(rig.asked, [.notifications], "the answer is read, with no second prompt")
    }

    /// macOS already holds a denial when step 3 opens: the row offers System Settings at once, with no click
    /// on Allow and no prompt. The same holds when the person reaches the step from step 2.
    func test_denialShowsWhenTheStepOpens() async throws {
        let rig = GuideRig(try Scenes.world("busy"))
        rig.held = .denied
        let screen = try await rig.screen(OnboardingFlow.permissions)
        await ScreenAudit.settle { screen.control("AXButton", "Open System Settings") != nil }
        XCTAssertNotNil(screen.control("AXButton", "Open System Settings"), "the denial shows without a click on Allow")
        XCTAssertNil(screen.control("AXButton", "Allow…"))
        XCTAssertTrue(screen.elements.contains { $0.name == "Off in System Settings" })
        XCTAssertEqual(rig.asked, [], "reading the answer shows no prompt")
        XCTAssertEqual(rig.guide.grants[.notifications], .denied)

        let walked = GuideRig(try Scenes.world("busy"))
        walked.held = .denied
        walked.guide.open(at: OnboardingFlow.connect)
        XCTAssertNil(walked.guide.grants[.notifications], "step 2 reads nothing")
        walked.guide.primary()
        XCTAssertEqual(walked.guide.step, OnboardingFlow.permissions)
        await ScreenAudit.settle { walked.guide.grants[.notifications] != nil }
        XCTAssertEqual(walked.guide.grants[.notifications], .denied)
        XCTAssertEqual(walked.asked, [])

        let allowed = GuideRig(try Scenes.world("busy"))
        allowed.held = .allowed
        let granted = try await allowed.screen(OnboardingFlow.permissions)
        await ScreenAudit.settle { granted.elements.contains { $0.name == "Allowed" } }
        XCTAssertTrue(granted.elements.contains { $0.name == "Allowed" })
        XCTAssertNil(granted.control("AXButton", "Allow…"))

        let fresh = GuideRig(try Scenes.world("busy"))
        let unasked = try await fresh.screen(OnboardingFlow.permissions)
        await fresh.guide.readAnswers()
        XCTAssertNotNil(unasked.control("AXButton", "Allow…"), "with no answer yet the row keeps its Allow button")
    }

    /// Terminal focus is automatic: its row has no Allow button, says so, and the sheet never asks macOS for it.
    func test_terminalRowNeedsNoAllowButton() async throws {
        let rig = GuideRig(try Scenes.world("busy"))
        rig.grant = .unavailable
        let screen = try await rig.screen(OnboardingFlow.permissions)
        let texts = screen.elements.map(\.name)
        let row = try XCTUnwrap(texts.first { $0.hasPrefix("Terminal focus") })
        XCTAssertTrue(row.contains("macOS asks once, the first time"), row)
        XCTAssertTrue(texts.contains("Automatic"))
        XCTAssertFalse(texts.contains { $0.contains("Open Terminal or iTerm2 first") })

        let allow = screen.elements.filter { $0.role == "AXButton" && $0.name == "Allow…" }
        XCTAssertEqual(allow.count, 1, "only notifications ask")
        XCTAssertTrue(try XCTUnwrap(allow.first).press())
        await ScreenAudit.settle { !rig.asked.isEmpty && rig.guide.asking.isEmpty }
        XCTAssertEqual(rig.asked, [.notifications])
        XCTAssertFalse(screen.elements.contains { $0.name.contains("Terminal or iTerm2") })
    }

    /// The sample card of step 6 answers Allow and Deny, by click and by key, shows the answer, and Try again
    /// asks again. No answer leaves the sheet, and no key answers a real request behind the sheet.
    func test_sampleCardAnswersAllowAndDeny() async throws {
        let world = try Scenes.world("needs-you")
        let rig = GuideRig(world)
        let asking = try XCTUnwrap(world.permissions.values.first { $0.risk == .low }, "a request ⌘↩ may answer")
        rig.model.handle(.click(asking.node))
        let screen = try await rig.screen(OnboardingFlow.keys)
        let shows = { (text: String) in screen.elements.contains { $0.role == "AXStaticText" && $0.name == text } }

        let answers: [(press: @MainActor () -> Void, title: String, line: String)] = [
            ({ _ = screen.button(startingWith: "Allow")?.press() }, "Allowed", "Claude Code runs the command."),
            ({ _ = screen.button(startingWith: "Deny")?.press() }, "Denied", "Claude Code does not run the command."),
            ({ screen.pressCommand("\r", code: 36) }, "Allowed", "Claude Code runs the command."),
            ({ screen.pressCommand("\u{7F}", code: 51) }, "Denied", "Claude Code does not run the command."),
        ]
        for answer in answers {
            XCTAssertFalse(shows("Allowed") || shows("Denied"), "the sample waits for its answer")
            answer.press()
            await ScreenAudit.settle { shows(answer.title) }
            XCTAssertTrue(shows(answer.title) && shows(answer.line), "the card shows \(answer.title)")
            XCTAssertNil(screen.button(startingWith: "Allow"), "an answered card offers no answer")
            XCTAssertTrue(try XCTUnwrap(screen.control("AXButton", "Try again")).press())
            await ScreenAudit.settle { screen.button(startingWith: "Allow") != nil }
            XCTAssertNotNil(screen.button(startingWith: "Deny"), "Try again asks again")
        }
        XCTAssertEqual(rig.sent.filter { if case .set = $0 { false } else { true } }, [], "the sample never reaches Core")

        var decided: [Intent] = []
        let board = AskBoard(looks: ShellLooks(), world: world) { decided.append($0) }
        let router = KeyRouter(model: rig.model, inspector: InspectorController(hub: FixedHub(fixed: world), world: world), board: board)
        XCTAssertEqual(router.run(.allow), .unused, "behind the sheet, ⌘↩ answers no real request")
        XCTAssertEqual(decided, [])
        rig.guide.finish()
        XCTAssertEqual(router.run(.allow), .done)
        XCTAssertEqual(decided, [.decide(asking.id, .allow(confirmed: false))])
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

    /// Chart 13's last row: the provider lists an applied step again because someone removed it by hand.
    /// The window shows a banner whose Restore turns the switch on again, which applies the step.
    /// A step the person turned off shows no banner.
    func test_removedSetupChangeShowsRestoreBanner() throws {
        let claude = ProviderID("claude-code")
        let hooks = Setting(key: Setup.key(claude, "hooks"), value: .bool(true))
        var world = Worlds.fresh(try Scenes.world("busy"))
        world = Self.feed(world, .intent(.set(hooks), from: SurfaceID("window")), from: ProviderID("halo"))
        world = Self.feed(world, .lifecycle(.setupApplied(step: "hooks")), from: claude)
        XCTAssertEqual(ChartLooks().look(ofSetup: world.setup[Worlds.hooks]), .applied)
        XCTAssertTrue(SetupRows.removed(world).isEmpty)

        world = Self.feed(world, .lifecycle(.setupListed(step: "hooks")), from: claude)
        XCTAssertEqual(SetupRows.removed(world).map(\.id), [Worlds.hooks])

        var chosen: [Intent] = []
        let banner = EmptyStates(facts: WorldFacts(world, looks: ChartLooks()), removed: SetupRows.removed(world), openSetup: {}) { row, on in
            chosen.append(.set(Setting(key: row.setting, value: .bool(on))))
        }
        let size = CGSize(width: 900, height: 200)
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: size))
        let screen = ScreenAudit("restore", backdrop: Backdrop(size: size, sky: sky), content: banner)
        XCTAssertTrue(screen.elements.contains { $0.role == "AXStaticText" && $0.name == "Someone removed the hooks change from Claude Code." })
        let restore = try XCTUnwrap(screen.elements.first { $0.role == "AXButton" && $0.name == "Restore" })
        XCTAssertTrue(restore.press())
        XCTAssertEqual(chosen, [.set(hooks)])

        let restored = Self.feed(world, .intent(chosen[0], from: SurfaceID("window")), from: ProviderID("halo"))
        XCTAssertEqual(ChartLooks().look(ofSetup: restored.setup[Worlds.hooks]), .applying)
        XCTAssertTrue(SetupRows.removed(restored).isEmpty)

        let off = Setting(key: Setup.key(claude, "hooks"), value: .bool(false))
        var declined = Self.feed(world, .intent(.set(off), from: SurfaceID("window")), from: ProviderID("halo"))
        declined = Self.feed(declined, .lifecycle(.setupListed(step: "hooks")), from: claude)
        XCTAssertTrue(SetupRows.removed(declined).isEmpty, "a step turned off asks nothing")
    }

    private static func feed(_ world: World, _ kind: EventKind, from provider: ProviderID) -> World {
        reduce(world, Event(id: EventID(UUID().uuidString), at: world.at, provider: provider, subject: NodeID("halo/core"), kind: kind)).0
    }

    /// A `set` intent from the hub socket can store any number as the step. A number that is no step resumes at the first.
    func test_R19_aStoredStepNoIntegerHoldsResumesAtTheFirst() {
        for wild in [1e300, -1e300, 2.5] {
            XCTAssertEqual(OnboardingFlow.resume([OnboardingFlow.stepKey: .number(wild)]), OnboardingFlow.first)
        }
    }
}
