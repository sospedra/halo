import HaloKit
import XCTest

/// The settings the reducer reads: answers in Halo, Always allow, the folder for new sessions and the daily summary.
final class SettingReaderTests: XCTestCase {
    let core = NodeID("halo/core")
    let pid = PermissionID("claude-code/permission/p1")

    func session(_ id: NodeID, at seconds: TimeInterval, project: ProjectID = Kit.lantern) -> Event {
        let seed = NodeSeed(kind: .session, project: project, hints: NameHints(title: id.raw))
        return Kit.event(.appeared(seed), id, at: seconds, id: "a-\(id.raw)")
    }

    func asking(_ world: World, _ call: ToolCall = Kit.call("t1")) -> (World, [Effect]) {
        let request = PermissionRequest(id: pid, call: call)
        return reduce(world, Kit.event(.blocked(.permission(request)), at: 2, id: "b1"))
    }

    func settled(_ settings: [String: SettingValue]) -> World {
        var world = reduce(Kit.live(), session(Kit.s1, at: 1)).0
        world.settings.merge(settings) { _, new in new }
        return world
    }

    // MARK: - Permissions

    func test_R3_answerInHaloOffPassesTheRequestToTheAgentsDialog() {
        let (world, effects) = asking(settled(["permissions.answerInHalo": .bool(false)]))
        XCTAssertEqual(world.permissions[pid]?.state, "passed")
        XCTAssertEqual(effects.commands, [.decide(pid, .pass)])
        XCTAssertEqual(effects.notices.map(\.choices), [[]], "a plain Needs you notice, with no answer in it")
        XCTAssertNil(effects.notices.first?.permission)
        XCTAssertEqual(world.nodes[Kit.s1]?.state, "live.blocked", "the node still needs you")
    }

    func test_R3_answerInHaloOnHoldsTheRequest() {
        let (world, effects) = asking(settled([:]))
        XCTAssertEqual(world.permissions[pid]?.state, "pending")
        XCTAssertEqual(effects.commands, [])
        XCTAssertEqual(effects.notices.count, 1)
    }

    func test_R3_offerAlwaysOffAllowsOnce() {
        let (asked, _) = asking(settled(["permissions.offerAlways": .bool(false)]))
        let (world, effects) = reduce(asked, Kit.intent(.decide(pid, .allowAlways), at: 3))
        XCTAssertEqual(world.permissions[pid]?.state, "answered")
        XCTAssertEqual(effects.commands, [.decide(pid, .allow(confirmed: true))])
        let (_, standing) = reduce(asking(settled([:])).0, Kit.intent(.decide(pid, .allowAlways), at: 3))
        XCTAssertEqual(standing.commands, [.decide(pid, .allowAlways)])
    }

    // MARK: - New sessions

    func test_startWithNoFolderTakesTheSettingThenTheLastUsedProject() {
        let other = ProjectID("/Users/dev/code/meridian")
        var world = reduce(settled([:]), session(Kit.s2, at: 5, project: other)).0
        let start = Intent.start(ProjectID(""), prompt: "hello", name: nil)
        XCTAssertEqual(reduce(world, Kit.intent(start, at: 6)).1.commands, [.start(other, prompt: "hello", name: nil)])
        world.settings["sessions.folder"] = .text("/Users/dev/code/inbox-digest")
        XCTAssertEqual(reduce(world, Kit.intent(start, at: 6)).1.commands,
                       [.start(ProjectID("/Users/dev/code/inbox-digest"), prompt: "hello", name: nil)])
        let named = Intent.start(Kit.lantern, prompt: "hi", name: "x")
        XCTAssertEqual(reduce(world, Kit.intent(named, at: 6)).1.commands, [.start(Kit.lantern, prompt: "hi", name: "x")])
    }

    // MARK: - Daily summary

    func test_R10_dailySummaryPostsTheTokensAndCostOfTheDay() throws {
        var world = settled([:])
        world = reduce(world, Kit.event(.measured(.tokens(TokenCount(input: 1_000_000, output: 500_000))), at: 2, id: "m1")).0
        world = reduce(world, Kit.event(.measured(.cost(Decimal(string: "8.93")!)), at: 3, id: "m2")).0
        let fired = Kit.event(.timer(DailySummary.timer), core, at: 4, provider: Kit.halo, id: "t1")
        let notice = try XCTUnwrap(reduce(world, fired).1.notices.first)
        XCTAssertEqual(notice.kind, .usage)
        XCTAssertEqual(notice.body, "1.5M tokens · $8.93 · 1 session")
        world.settings[DailySummary.key] = .text("off")
        XCTAssertEqual(reduce(world, fired).1.notices, [])
    }

    func test_dailySummaryTimeReadsTheSetting() {
        XCTAssertEqual(DailySummary.time([:])?.hour, 18)
        XCTAssertEqual(DailySummary.time([DailySummary.key: .text("07:30")])?.minute, 30)
        XCTAssertNil(DailySummary.time([DailySummary.key: .text("off")]))
    }
}
