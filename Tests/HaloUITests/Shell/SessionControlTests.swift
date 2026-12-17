import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// The reducer behind a window's model, with no runtime. Each event reduces at once, its patch reaches the
/// model, and its commands are kept.
@MainActor final class ReducedCore {
    static let start = Date(timeIntervalSince1970: 1_797_292_800)
    static let core = NodeID("halo/core")
    static let halo = ProviderID("halo")
    static let claude = ProviderID("claude-code")

    private(set) var world = World(at: start)
    let model = ShellModel(looks: ShellLooks())
    private(set) var commands: [Command] = []
    private var count = 0

    func feed(_ kind: EventKind, about subject: NodeID = core, from provider: ProviderID = claude) {
        count += 1
        let event = Event(id: EventID("e\(count)"), at: Self.start.addingTimeInterval(Double(count)), provider: provider, subject: subject, kind: kind)
        let (next, effects) = reduce(world, event)
        world = next
        for effect in effects {
            switch effect {
            case .publish(let patch): model.apply(patch)
            case .command(_, let command): commands.append(command)
            default: break
            }
        }
    }

    func send(_ intent: Intent) {
        feed(.intent(intent, from: SurfaceID("window")), from: Self.halo)
    }

    /// One launch of Halo, up to the end of the first scan.
    func launch() {
        commands = []
        for step in [Lifecycle.launched, .loaded, .caughtUp] { feed(.lifecycle(step), from: Self.halo) }
    }

    func session(_ id: NodeID, _ name: String, pid: Int32? = nil, project: String = "/Users/dev/code/lantern") {
        let seed = NodeSeed(kind: .session, project: ProjectID(project), hints: NameHints(title: name))
        feed(.appeared(seed), about: id)
        if let pid { feed(.measured(.pid(pid)), about: id) }
    }
}

/// Round 1 in the window: the banner of a hidden session, the quit dialog and the launch sheet.
@MainActor final class SessionControlTests: XCTestCase {
    let a = NodeID("claude-code/session/a")
    let b = NodeID("claude-code/session/b")
    let c = NodeID("claude-code/session/c")

    func started() -> ReducedCore {
        let core = ReducedCore()
        core.launch()
        return core
    }

    func banners(_ core: ReducedCore) -> [HiddenBannerRow] { HiddenBanner.rows(core.model.world) }

    // MARK: - The banner

    /// A hidden session that rests, then runs again, with its banner on show.
    func awake() -> ReducedCore {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth", pid: 300)
        core.feed(.vanished, about: a)
        core.send(.hide(.node(a), true))
        core.send(.hide(.node(b), true))
        core.session(a, "web-perf", pid: 101)
        return core
    }

    func test_hiddenSessionThatGoesLiveShowsABanner() throws {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth", pid: 300)
        core.feed(.vanished, about: a)
        core.send(.hide(.node(a), true))
        core.send(.hide(.node(b), true))
        XCTAssertEqual(banners(core), [], "a hidden session that rests, and one that already ran, show no banner")

        core.session(a, "web-perf", pid: 101)
        XCTAssertEqual(banners(core), [HiddenBannerRow(id: a, name: "web-perf")])
        core.feed(.turnStarted(TurnStart(summary: "go")), about: a)
        core.feed(.turnEnded(.ok), about: a)
        core.feed(.turnStarted(TurnStart(summary: "again")), about: a)
        XCTAssertEqual(banners(core).count, 1, "one banner, however long it runs")
        XCTAssertTrue(core.model.world.isHidden(a), "it stays hidden while the banner asks")

        var sent: [Intent] = []
        let view = HiddenBanners(rows: banners(core)) { sent.append($0) }
        let size = CGSize(width: 900, height: 200)
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: size))
        let screen = ScreenAudit("hidden", backdrop: Backdrop(size: size, sky: sky), content: view)
        XCTAssertTrue(screen.elements.contains { $0.role == "AXStaticText" && $0.name == "web-perf is hidden and runs again." })
        let buttons = screen.elements.filter { $0.role == "AXButton" }.map(\.name)
        XCTAssertEqual(buttons, ["Keep hidden", "Unhide"])
        let unhide = try XCTUnwrap(screen.elements.first { $0.role == "AXButton" && $0.name == "Unhide" })
        XCTAssertTrue(unhide.press())
        XCTAssertEqual(sent, [.hide(.node(a), false)])

        core.send(sent[0])
        XCTAssertEqual(banners(core), [])
        XCTAssertFalse(core.model.world.isHidden(a), "Unhide shows it again")
    }

    func test_keepHiddenStopsTheBanner() throws {
        let core = awake()
        let row = try XCTUnwrap(banners(core).first)
        XCTAssertEqual(HiddenBanner.keepHidden(row), .hide(.node(a), true))

        core.send(HiddenBanner.keepHidden(row))
        XCTAssertEqual(banners(core), [])
        XCTAssertTrue(core.model.world.isHidden(a), "it stays hidden")

        core.feed(.vanished, about: a)
        core.session(a, "web-perf", pid: 102)
        core.feed(.turnStarted(TurnStart(summary: "go")), about: a)
        XCTAssertEqual(banners(core), [], "never again for this session")
        XCTAssertTrue(core.model.world.isHidden(a))

        core.feed(.vanished, about: b)
        core.session(b, "auth", pid: 301)
        XCTAssertEqual(banners(core).map(\.name), ["auth"], "another hidden session still gets its banner")
    }

    // MARK: - The lists

    func test_theMenuBarListSkipsHiddenSessions() {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth", pid: 300)
        core.session(c, "docs", pid: 500, project: "/Users/dev/code/meridian")
        let live = core.model.facts.liveSessions
        XCTAssertEqual(Set(MenuBarList.sessions(live, in: core.model.world)), [a, b, c])
        core.send(.hide(.node(a), true))
        XCTAssertEqual(Set(MenuBarList.sessions(live, in: core.model.world)), [b, c])
        core.send(.hide(.project(ProjectID("/Users/dev/code/meridian")), true))
        XCTAssertEqual(MenuBarList.sessions(live, in: core.model.world), [b])
    }

    func test_theNodeMenuHidesAndEndsASession() throws {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth")
        let world = core.model.world
        let items = SessionMenu.actions(for: try XCTUnwrap(world.nodes[a]), in: world)
        XCTAssertEqual(items.map(\.title), ["Hide from Halo", "End session…", "Hide project"])
        XCTAssertEqual(items.map(\.intent), [.hide(.node(a), true), .end(a), .hide(.project(ProjectID("/Users/dev/code/lantern")), true)])
        XCTAssertEqual(items[1].confirm?.button, "End session", "End asks first")
        XCTAssertNil(items[0].confirm)
        XCTAssertTrue(items[1].isEnabled)
        let unknown = SessionMenu.actions(for: try XCTUnwrap(world.nodes[b]), in: world)
        XCTAssertFalse(unknown[1].isEnabled, "Halo does not know the process of this session")

        let stop = SessionMenu.stopAll(world)
        XCTAssertEqual(stop.intent, .park)
        XCTAssertEqual(stop.confirm?.title, "Stop 1 session?")
        XCTAssertFalse(SessionMenu.stopAll(World(at: .distantPast)).isEnabled)
    }

    // MARK: - Quit

    func test_quitAsksOnlyWhenASessionIsLive() {
        let core = started()
        XCTAssertEqual(QuitPlan.make(core.model.world), .quit, "no session: Halo quits at once")

        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth", pid: 300)
        core.feed(.vanished, about: b)
        let question = QuitQuestion(live: 1)
        XCTAssertEqual(QuitPlan.make(core.model.world), .ask(question), "one session runs, one rests")
        XCTAssertEqual(question.message, "1 session is running.")
        XCTAssertEqual(QuitChoice.allCases.map(\.title), ["Quit Halo", "Quit and end sessions", "Cancel"])

        let cancel = QuitAnswer(.cancel, doNotAskAgain: true)
        XCTAssertFalse(cancel.quits)
        XCTAssertEqual(cancel.intents, [], "a cancelled quit stores nothing")
        let keep = QuitAnswer(.quit)
        XCTAssertTrue(keep.quits)
        XCTAssertEqual(keep.intents, [], "Quit Halo leaves the sessions running")
        XCTAssertEqual(QuitAnswer(.quitAndEnd).intents, [.park])

        let quiet = QuitAnswer(.quit, doNotAskAgain: true)
        XCTAssertEqual(quiet.intents, [.set(Setting(key: "general.warnBeforeQuit", value: .bool(false)))])
        for intent in quiet.intents { core.send(intent) }
        XCTAssertEqual(QuitPlan.make(core.model.world), .quit, "the warning is off")

        core.send(.set(Setting(key: "general.warnBeforeQuit", value: .bool(true))))
        XCTAssertEqual(QuitPlan.make(core.model.world), .ask(question))
        core.feed(.vanished, about: a)
        XCTAssertEqual(QuitPlan.make(core.model.world), .quit, "the last session ended")
    }

    // MARK: - The launch sheet

    /// Three sessions that Halo ended and parked. The docs session is hidden.
    func parked(_ setting: String? = nil) -> ReducedCore {
        let core = started()
        core.session(a, "web-perf", pid: 100)
        core.session(b, "auth", pid: 300)
        core.session(c, "docs", pid: 500)
        core.send(.hide(.node(c), true))
        if let setting { core.send(.set(Setting(key: "sessions.resumeAtLaunch", value: .text(setting)))) }
        core.send(.park)
        for id in [a, b, c] { core.feed(.vanished, about: id) }
        return core
    }

    func offer(_ core: ReducedCore) -> ResumeOffer {
        let offer = ResumeOffer { core.send($0) }
        offer.observe(core.model.world, isLive: core.model.facts.isLive)
        return offer
    }

    func test_launchResumesOnlyTheTickedSessions() {
        let core = parked()
        core.launch()
        let offer = offer(core)
        XCTAssertTrue(offer.isOpen)
        XCTAssertEqual(offer.title, "Resume 3 sessions")
        XCTAssertEqual(offer.rows.map(\.name), ["auth", "docs", "web-perf"])
        XCTAssertEqual(offer.rows.map(\.project), ["lantern", "lantern", "lantern"])
        XCTAssertEqual(offer.ticked, [a, b], "a hidden session starts with no tick")

        offer.toggle(b)
        offer.resume()
        XCTAssertEqual(core.commands, [.resume(a, prompt: nil)], "only the ticked session")
        XCTAssertFalse(offer.isOpen)
        XCTAssertEqual(core.model.world.parked, [:], "the rest is forgotten")

        core.send(.park)
        offer.observe(core.model.world, isLive: true)
        XCTAssertFalse(offer.isOpen, "the sheet belongs to the launch")
    }

    /// The sheet as VoiceOver reads it: its title, one tick box per session, Not now and Resume.
    func test_theLaunchSheetShowsATickBoxPerSessionAndItsTwoButtons() throws {
        let core = parked()
        core.launch()
        let offer = offer(core)
        let size = CGSize(width: 900, height: 600)
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: size))
        let screen = ScreenAudit("resume", backdrop: Backdrop(size: size, sky: sky), content: ResumeOverlay(offer: offer))
        let names = screen.elements.map(\.name)
        XCTAssertTrue(names.contains("Resume 3 sessions"))
        for row in ["auth, lantern", "docs, lantern, hidden", "web-perf, lantern"] {
            XCTAssertTrue(names.contains(row), "no tick box for \(row) in \(names)")
        }
        let hidden = try XCTUnwrap(screen.elements.first { $0.name == "docs, lantern, hidden" })
        XCTAssertEqual(hidden.value, "not ticked")
        XCTAssertTrue(hidden.press())
        XCTAssertEqual(offer.ticked, [a, b, c], "a tick on the hidden session")

        let buttons = screen.elements.filter { $0.role == "AXButton" }.map(\.name)
        XCTAssertTrue(buttons.contains("Not now") && buttons.contains("Resume"), "\(buttons)")
        let resume = try XCTUnwrap(screen.elements.first { $0.role == "AXButton" && $0.name == "Resume" })
        XCTAssertTrue(resume.press())
        XCTAssertEqual(core.commands, [.resume(a, prompt: nil), .resume(b, prompt: nil), .resume(c, prompt: nil)])
    }

    func test_aTickResumesAHiddenSessionAndNotNowResumesNone() {
        let ticked = parked()
        ticked.launch()
        let first = offer(ticked)
        first.toggle(c)
        first.toggle(a)
        first.resume()
        XCTAssertEqual(ticked.commands, [.resume(b, prompt: nil), .resume(c, prompt: nil)])

        let later = parked()
        later.launch()
        let second = offer(later)
        second.notNow()
        XCTAssertEqual(later.commands, [])
        XCTAssertFalse(second.isOpen)
        XCTAssertEqual(later.model.world.parked, [:])
    }

    func test_resumeAtLaunchAlwaysAndNever() {
        let always = parked("always")
        always.launch()
        XCTAssertEqual(always.commands, [.resume(a, prompt: nil), .resume(b, prompt: nil)], "all but the hidden one")
        XCTAssertFalse(offer(always).isOpen, "no sheet")
        XCTAssertEqual(always.model.world.parked, [:])

        let never = parked("never")
        never.launch()
        XCTAssertEqual(never.commands, [])
        XCTAssertFalse(offer(never).isOpen, "no sheet")
        XCTAssertEqual(never.model.world.parked, [:], "forgotten")

        let ask = parked("ask")
        ask.launch()
        XCTAssertEqual(ask.commands, [])
        XCTAssertTrue(offer(ask).isOpen, "ask shows the sheet")
    }

    func test_theSheetWaitsForTheEndOfTheFirstScan() {
        let core = parked()
        core.feed(.lifecycle(.launched), from: ReducedCore.halo)
        core.feed(.lifecycle(.loaded), from: ReducedCore.halo)
        let offer = ResumeOffer { core.send($0) }
        offer.observe(core.model.world, isLive: core.model.facts.isLive)
        XCTAssertFalse(offer.isOpen)
        core.feed(.lifecycle(.caughtUp), from: ReducedCore.halo)
        offer.observe(core.model.world, isLive: core.model.facts.isLive)
        XCTAssertTrue(offer.isOpen)
    }
}
