#if DEBUG
import HaloFixtures
import HaloKit
import HaloUI
import XCTest

final class NoticeRoutingTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000)

    func notice(_ name: String, node: String? = nil, permission: String? = nil) -> Notice {
        Notice(
            id: NoticeID("notice/\(name)"), kind: .turnFinished, title: name, body: "Turn finished",
            node: node.map(NodeID.init), permission: permission.map(PermissionID.init)
        )
    }

    func test_noticesWithinFiveSecondsMergeIntoOne() {
        var group = NoticeGroup()
        XCTAssertEqual(group.add(notice("web-perf"), at: start), [.post(notice("web-perf"))])
        let steps = group.add(notice("halo-core"), at: start + 4)
        XCTAssertEqual(steps.first, .retract(NoticeID("notice/web-perf")))
        guard case .post(let merged)? = steps.last else { return XCTFail("no merged notice") }
        XCTAssertEqual(merged.title, "2 updates")
        XCTAssertTrue(merged.body.contains("web-perf") && merged.body.contains("halo-core"))
    }

    func test_aNoticeAfterFiveSecondsOfQuietStandsAlone() {
        var group = NoticeGroup()
        _ = group.add(notice("web-perf"), at: start)
        XCTAssertEqual(group.add(notice("halo-core"), at: start + 6), [.post(notice("halo-core"))])
    }

    func test_aPermissionNoticeKeepsItsButtonsAndNeverMerges() {
        var group = NoticeGroup()
        _ = group.add(notice("web-perf"), at: start)
        let ask = notice("auth", permission: "claude-code/permission/1")
        XCTAssertEqual(group.add(ask, at: start + 1), [.post(ask)])
    }

    func test_theNodeInspectedInTheFocusedWindowGetsNoNotice() async {
        let base = Recorder()
        let router = NoticeRouter(base) { Date(timeIntervalSince1970: 1_000) }
        await router.watch(NodeID("claude-code/session/a"))
        await router.post(notice("a", node: "claude-code/session/a"))
        await router.post(notice("b", node: "claude-code/session/b"))
        XCTAssertEqual(base.posted.map(\.title), ["b"])
    }
}

final class ShellRuleTests: XCTestCase {
    func test_hidingTheLastWayInTurnsTheOtherBackOn() {
        let bothOff: [String: SettingValue] = [ShellSettings.menuBarIcon: .bool(false), ShellSettings.dockIcon: .bool(false)]
        XCTAssertEqual(
            ShellSettings.oneWayIn(bothOff, changed: [ShellSettings.menuBarIcon]),
            Setting(key: ShellSettings.dockIcon, value: .bool(true))
        )
        XCTAssertEqual(
            ShellSettings.oneWayIn(bothOff, changed: [ShellSettings.dockIcon]),
            Setting(key: ShellSettings.menuBarIcon, value: .bool(true))
        )
        XCTAssertNil(ShellSettings.oneWayIn([ShellSettings.menuBarIcon: .bool(false)], changed: [ShellSettings.menuBarIcon]))
    }

    func test_theCameraCentersInTheSpaceTheInspectorLeaves() {
        let size = CGSize(width: 1280, height: 800)
        let bounds = CGRect(x: -100, y: -100, width: 200, height: 200)
        let open = CameraPlan.fit(bounds, in: size, inset: 444)
        let plain = CameraPose.fit(bounds, in: CGSize(width: 1280 - 444, height: 800))
        XCTAssertEqual(open.zoom, plain.zoom)
        XCTAssertEqual(open.center.x, plain.center.x + 222 / plain.zoom, accuracy: 0.001)
        let centered = CameraPlan.center(CGPoint(x: 10, y: 20), zoom: 2, inset: 400)
        XCTAssertEqual(centered.center, CGPoint(x: 110, y: 20))
        XCTAssertEqual(CameraPlan.center(CGPoint(x: 10, y: 20), zoom: 2, inset: 0).center, CGPoint(x: 10, y: 20))
    }

    func test_theStatusCountsOfTheBusyWorldMatchTheGraphBoard() throws {
        let world = try PreviewHub.fixture("busy").fixed
        let facts = WorldFacts(world, looks: ShellLooks())
        XCTAssertEqual(facts.working, 4)
        XCTAssertEqual(facts.idle, 3)
        XCTAssertEqual(facts.needsYou, 1)
        XCTAssertGreaterThanOrEqual(facts.waiting, 1)
        XCTAssertTrue(facts.hasRecentSession)
    }

    func test_theProviderLinkPicksTheEmptyState() {
        var world = World(at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(WorldFacts(world, looks: ShellLooks()).link, .unknown)
        world.providers = [ProviderID("claude-code"): "absent"]
        XCTAssertEqual(WorldFacts(world, looks: ShellLooks()).link, .absent)
        world.providers[ProviderID("other")] = "hookless"
        XCTAssertEqual(WorldFacts(world, looks: ShellLooks()).link, .hookless)
        world.core = "live"
        XCTAssertFalse(WorldFacts(world, looks: ShellLooks()).hasRecentSession)
        XCTAssertTrue(WorldFacts(world, looks: ShellLooks()).isLive)
    }

    @MainActor func test_theShellCopyKeepsSettingsCoreAndMutes() {
        let model = ShellModel(looks: ShellLooks())
        var patch = WorldPatch(at: Date(timeIntervalSince1970: 0))
        patch.settings = [ShellSettings.menuBarIcon: .bool(false)]
        patch.core = "live"
        patch.muted = [.project(ProjectID("halo"))]
        model.apply(patch)
        XCTAssertFalse(model.flag(ShellSettings.menuBarIcon))
        XCTAssertTrue(model.flag(ShellSettings.dockIcon))
        XCTAssertTrue(model.facts.isLive)
        XCTAssertEqual(model.world.muted, [.project(ProjectID("halo"))])
    }
}

/// The toolbar and the menu bar read the facts of the shell's model. The model keeps them in step with each patch.
final class ShellFactsTests: XCTestCase {
    /// The busy day through the reducer, then sessions that need you, fail, go dormant and leave.
    /// After every patch the model's facts are the facts of its whole World.
    @MainActor func test_factsFollowPatches() throws {
        let model = ShellModel(looks: ShellLooks())
        var world = World(at: .distantPast)
        var seen: [WorldFacts] = []
        for event in try FixtureProvider.load(Checkout.fixtures.appending(path: "logs/busy-day.jsonl")) + Self.lateDay() {
            let (next, effects) = reduce(world, event)
            world = next
            for case .publish(let patch) in effects { model.apply(patch) }
            XCTAssertEqual(model.facts, WorldFacts(model.world, looks: model.looks), "\(event.id.raw) \(event.kind.name)")
            seen.append(model.facts)
        }
        XCTAssertTrue(seen.contains { $0.working > 0 && $0.idle > 0 })
        XCTAssertTrue(seen.contains { $0.needsYou > 0 && $0.waiting > 0 })
        XCTAssertTrue(seen.contains { $0.liveSessions.count >= 3 })
        XCTAssertTrue(seen.contains { $0.isLive && $0.link == .hooked })
        XCTAssertEqual(seen.last?.liveSessions, [], "every session ended, vanished or was swept")
        XCTAssertEqual(seen.last?.hasRecentSession, false, "the last dormant session rested two days")

        model.show(world)
        XCTAssertEqual(model.facts, WorldFacts(world, looks: model.looks))
    }

    /// The toolbar reads the usage summary, and the banners of the window read the small tables of the World.
    /// A tool call of a session changes neither, so neither draws again. A setting and a plan window do.
    @MainActor func test_aToolCallRedrawsNoChrome() throws {
        let model = ShellModel(looks: ShellLooks())
        let day = try FixtureProvider.load(Checkout.fixtures.appending(path: "logs/busy-day.jsonl"))
        let world = day.reduce(World(at: .distantPast)) { reduce($0, $1).0 }
        model.show(world)
        let session = try XCTUnwrap(model.facts.liveSessions.first)
        let draws = DrawCount()
        func watch() {
            withObservationTracking {
                _ = model.usage(at: world.at)
                _ = model.tables.settings
                _ = model.ui.isHistory
            } onChange: { draws.add() }
        }

        model.apply(WorldPatch(at: world.at))
        watch()
        let call = ToolCall(id: ToolCallID("chrome-call"), tool: "Bash", verb: .run, summary: "ls")
        let event = Event(id: EventID("chrome-1"), at: world.at.addingTimeInterval(1), provider: ProviderID("claude-code"), subject: session, kind: .toolStarted(call))
        let patches = reduce(world, event).1.compactMap { effect -> WorldPatch? in
            if case .publish(let patch) = effect { patch } else { nil }
        }
        XCTAssertFalse(patches.allSatisfy(\.nodes.isEmpty), "the tool call changes its session")
        for patch in patches { model.apply(patch) }
        XCTAssertEqual(draws.count, 0, "a tool call draws no chrome again")
        XCTAssertNotNil(model.world.nodes[session]?.inFlight.first { $0.id == call.id }, "the World still took the call")

        var setting = WorldPatch(at: world.at.addingTimeInterval(2))
        setting.settings = ["appearance.textSize": .text("large")]
        model.apply(setting)
        XCTAssertEqual(draws.count, 1, "a setting draws the chrome again")
        XCTAssertEqual(model.tables.settings["appearance.textSize"], .text("large"))

        watch()
        var plan = WorldPatch(at: world.at.addingTimeInterval(3))
        plan.usage = [UsageWindow(name: "session", used: 0.5, resetsAt: nil)]
        model.apply(plan)
        XCTAssertEqual(draws.count, 2, "a plan window draws the usage capsule again")
        XCTAssertNotNil(model.usage.gauge)
    }

    /// After the busy day: a request on one session, then each live session vanishes or ends, an hourly sweep,
    /// and a reading two days later.
    static func lateDay() throws -> [Event] {
        let day = try FixtureProvider.load(Checkout.fixtures.appending(path: "logs/busy-day.jsonl"))
        let end = try XCTUnwrap(day.last?.at)
        let world = day.reduce(World(at: .distantPast)) { reduce($0, $1).0 }
        let live = WorldFacts(world, looks: ShellLooks()).liveSessions.sorted { $0.raw < $1.raw }
        let call = ToolCall(id: ToolCallID("late-call"), tool: "Bash", verb: .run, summary: "rm -rf build")
        let ask = PermissionRequest(id: PermissionID("late-ask"), call: call)
        var kinds: [(EventKind, NodeID)] = live.prefix(1).flatMap { [(.blocked(.permission(ask)), $0), (.unblocked, $0)] }
        kinds += live.enumerated().map { index, id in (index % 2 == 0 ? EventKind.vanished : .ended, id) }
        kinds.append((.timer(TimerID(chart: "core", instance: "core", name: "sweep")), NodeID("halo/core")))
        var events = kinds.enumerated().map { index, kind in
            Event(id: EventID("late-\(index)"), at: end.addingTimeInterval(Double(index + 1) * 30), provider: ProviderID("claude-code"), subject: kind.1, kind: kind.0)
        }
        let usage = UsageWindow(name: "session", used: 0.1, resetsAt: nil)
        events.append(Event(id: EventID("late-usage"), at: end.addingTimeInterval(2 * 86_400), provider: ProviderID("claude-code"), subject: NodeID("halo/core"), kind: .usageWindow(usage)))
        return events
    }
}

/// Counts the times an observed read asked to draw again.
final class DrawCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}

final class Recorder: Notifier, @unchecked Sendable {
    private let lock = NSLock()
    private var notices: [Notice] = []

    var posted: [Notice] { lock.withLock { notices } }

    func post(_ notice: Notice) async { lock.withLock { notices.append(notice) } }
    func retract(_ id: NoticeID) async {}
    func actions() -> AsyncStream<NoticeAction> { AsyncStream { $0.finish() } }
}
#endif
