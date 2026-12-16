#if DEBUG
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

final class Recorder: Notifier, @unchecked Sendable {
    private let lock = NSLock()
    private var notices: [Notice] = []

    var posted: [Notice] { lock.withLock { notices } }

    func post(_ notice: Notice) async { lock.withLock { notices.append(notice) } }
    func retract(_ id: NoticeID) async {}
    func actions() -> AsyncStream<NoticeAction> { AsyncStream { $0.finish() } }
}
#endif
