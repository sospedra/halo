import AppKit
import HaloKit
import HaloUI
import XCTest

/// Every setting key has a reader, and the readers of the window change what it draws and does.
@MainActor final class SettingReaderTests: XCTestCase {
    let webPerf = NodeID("claude-code/session/3137d47c5667")
    let dormant = NodeID("claude-code/session/433ce705a1e9")
    let prWatch = NodeID("claude-code/session/67da3d37d58c")
    let running = NodeID("system/process/41620")
    let listening = NodeID("system/process/41201")
    let linear = NodeID("claude-code/connection/lantern/linear")
    let artifact = NodeID("claude-code/artifact/02d1b2bb4999")

    func busy(_ settings: [String: SettingValue] = [:]) throws -> World {
        var world = try Scenes.world("busy")
        world.settings.merge(settings) { _, new in new }
        return world
    }

    func caption(_ scene: GraphScene, _ id: NodeID, line: Int) -> String? {
        let lines = scene.drawing(of: id)?.captions ?? []
        return lines.indices.contains(line) ? lines[line].text : nil
    }

    // MARK: - The table

    func test_everySettingKeyHasAReader() {
        let keys = SettingReaders.writtenKeys
        let missing = keys.filter { SettingReaders.entry(of: $0) == nil }.sorted()
        XCTAssertEqual(missing, [], "a setting with no reader")
        let stale = SettingReaders.all.map(\.key).filter { !keys.contains($0) }
        XCTAssertEqual(stale, [], "a reader of a key that Settings never writes")
        XCTAssertEqual(SettingReaders.all.count, Set(SettingReaders.all.map(\.key)).count, "one entry per key")
        XCTAssertTrue(SettingReaders.all.allSatisfy { !$0.reader.isEmpty })
        XCTAssertEqual(SettingReaders.entry(of: "general.openOn")?.module, .ui)
    }

    // MARK: - Appearance

    func test_appearanceSettingsChangeTheGraph() throws {
        let plain = Scenes.scene(try busy())
        let changed = Scenes.scene(try busy([
            "appearance.background": .text("plain"), "appearance.glow": .number(0.9), "appearance.lineWeight": .bool(false),
            "appearance.names": .text("straight"), "appearance.textSize": .number(1.3), "appearance.symbols": .bool(false),
        ]))
        let before = try XCTUnwrap(plain.drawing(of: webPerf))
        let after = try XCTUnwrap(changed.drawing(of: webPerf))
        XCTAssertGreaterThan(before.glow, 0)
        XCTAssertEqual(after.glow, min(1, before.glow * 2), accuracy: 0.0001, "glow at 0.9 is twice the default")
        XCTAssertNotNil(before.nameRadius)
        XCTAssertNil(after.nameRadius, "straight names")
        XCTAssertNotEqual(before.name?.style, after.name?.style, "text size")
        XCTAssertFalse(plain.options.flatSky)
        XCTAssertTrue(changed.options.flatSky, "a plain sky draws no color fields")
        XCTAssertFalse(changed.options.showsSymbols)

        let steady = plain.world.edges.values.sorted { $0.id.raw < $1.id.raw }.filter { $0.state == "steady" }
        let talks = try XCTUnwrap(steady.first { $0.kind == .talks && $0.volume > 0 }?.id)
        XCTAssertGreaterThan(try XCTUnwrap(plain.line(of: talks)).width, LineMetrics.width(volume: 0))
        XCTAssertEqual(try XCTUnwrap(changed.line(of: talks)).width, LineMetrics.width(volume: 0), "one weight for every line")

        let sky = SkyLook(settings: ["appearance.background": .text("plain"), "appearance.grain": .number(0.6)])
        XCTAssertTrue(sky.plain)
        XCTAssertEqual(sky.grain, 2 * SkyMetrics.grainOpacity, accuracy: 0.0001)
        XCTAssertEqual(SkyLook(settings: [:]).grain, SkyMetrics.grainOpacity, accuracy: 0.0001, "30% is the 7.5% of § Sky")
    }

    func test_performanceOverlayShowsTheFrameRate() throws {
        let scene = Scenes.scene(try busy())
        let view = GraphSKView(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        view.host(scene)
        XCTAssertFalse(view.showsFPS)
        scene.show(try busy(["advanced.performanceOverlay": .bool(true)]))
        XCTAssertTrue(view.showsFPS)
        XCTAssertTrue(view.showsDrawCount)
    }

    // MARK: - Sessions

    func test_sessionsSettingsKeepNodesOffTheGraph() throws {
        let shown = Scenes.scene(try busy())
        for id in [dormant, running, listening, linear, artifact] {
            XCTAssertEqual(shown.drawing(of: id)?.isGone, false, id.raw)
        }
        let filtered = Scenes.scene(try busy([
            "sessions.dormantFor": .text("1h"), "sessions.processes": .text("listening"),
            "sessions.connections": .bool(false), "sessions.artifacts": .text("none"),
        ]))
        for id in [dormant, running, linear, artifact] {
            XCTAssertEqual(filtered.drawing(of: id)?.isGone, true, id.raw)
        }
        XCTAssertEqual(filtered.drawing(of: listening)?.isGone, false, "a process that listens stays")
        let none = Scenes.scene(try busy(["sessions.processes": .text("none"), "sessions.dormantFor": .text("always")]))
        XCTAssertEqual(none.drawing(of: listening)?.isGone, true)
        XCTAssertEqual(none.drawing(of: dormant)?.isGone, false)
    }

    // MARK: - Usage & Cost

    func test_R10_costCaptionFollowsTheUsageSettings() throws {
        var world = try busy(["usage.costFor": .text("session")])
        let scene = Scenes.scene(world)
        scene.focused = webPerf
        XCTAssertTrue(caption(scene, webPerf, line: 1)?.contains("$1.84") == true)

        world.settings["usage.costFor"] = .text("today")
        scene.show(world)
        scene.costBaseline = [webPerf: 1]
        XCTAssertTrue(caption(scene, webPerf, line: 1)?.contains("$0.84") == true, "today: spent since the start of the day")

        let earlier = NodeID("claude-code/session/16fbf865f8fb")
        let becomes = Edge(from: earlier, to: webPerf, kind: .becomes, last: world.at)
        world.edges[becomes.id] = becomes
        world.settings["usage.costFor"] = .text("all")
        scene.show(world)
        XCTAssertTrue(caption(scene, webPerf, line: 1)?.contains("$2.22") == true, "all time: with the session it came from")

        world.settings["usage.showCost"] = .bool(false)
        scene.show(world)
        XCTAssertFalse(caption(scene, webPerf, line: 1)?.contains("$") ?? true)
    }

    func test_countdownOffKeepsTheSleepingRingFull() throws {
        let counting = Scenes.scene(try busy())
        counting.focused = prWatch
        XCTAssertTrue(caption(counting, prWatch, line: 0)?.hasPrefix("Next run in") == true)
        XCTAssertLessThan(try XCTUnwrap(counting.drawing(of: prWatch)?.wait), 1)
        let still = Scenes.scene(try busy(["usage.countdown": .bool(false)]))
        still.focused = prWatch
        XCTAssertTrue(caption(still, prWatch, line: 0)?.hasPrefix("Sleeping") == true)
        XCTAssertEqual(still.drawing(of: prWatch)?.wait, 1)
    }

    func test_costDayLoadsTheCostsAtTheStartOfToday() async throws {
        var morning = try busy()
        morning.nodes[webPerf]?.facts.cost = Decimal(string: "0.50")
        let scene = Scenes.scene(try busy())
        let day = CostDay(hub: FixedHub(fixed: morning))
        day.follow(scene)
        await day.settle()
        XCTAssertEqual(scene.costBaseline[webPerf], Decimal(string: "0.50"))
    }

    // MARK: - Permissions

    func test_R3_offerAlwaysOffTakesAlwaysAllowOffTheCards() throws {
        var world = try busy()
        let pid = PermissionID("claude-code/permission/p1")
        world.permissions[pid] = Permission(id: pid, node: webPerf, call: ToolCall(id: ToolCallID("t1"), tool: "Bash", verb: .run, summary: "swift build"),
                                            risk: .low, state: "pending", since: world.at)
        XCTAssertEqual(Asks.pending(world, ShellLooks()).first?.offersAlways, true)
        world.settings["permissions.offerAlways"] = .bool(false)
        XCTAssertEqual(Asks.pending(world, ShellLooks()).first?.offersAlways, false)
    }

    // MARK: - The shell

    func test_shellReadsOpenOnUpdatesAndThePort() {
        XCTAssertNil(ShellSettings.opening([:]))
        var machine = UIMachine()
        machine.handle(ShellSettings.opening(["general.openOn": .text("history")])!)
        XCTAssertTrue(machine.isHistory, "the window opens on History")

        XCTAssertEqual(ShellSettings.updates([:]), .init(automatic: true, channels: []))
        XCTAssertEqual(ShellSettings.updates(["updates.install": .text("ask"), "updates.channel": .text("beta")]),
                       .init(automatic: false, channels: ["beta"]))
        XCTAssertEqual(ShellSettings.hookPort(["advanced.port": .number(47700)]), 47700)
        XCTAssertNil(ShellSettings.hookPort(["advanced.port": .number(80)]), "no port under 1024")

        var seen = SeenSettings(["updates.checkNow": .number(1)])
        var patch = WorldPatch(at: .distantPast)
        patch.settings = ["updates.checkNow": .number(1)]
        XCTAssertNil(seen.fresh("updates.checkNow", in: patch), "the launch patch repeats an old request")
        patch.settings = ["updates.checkNow": .number(2)]
        XCTAssertEqual(seen.fresh("updates.checkNow", in: patch).map(ShellSettings.asks), true)
        XCTAssertNil(seen.fresh("updates.checkNow", in: patch), "one act per press")
        XCTAssertFalse(ShellSettings.asks(.bool(false)))
    }

    // MARK: - Advanced

    func test_R9_debugViewListsUnknownEvents() {
        let start = World(at: Date(timeIntervalSinceReferenceDate: 800_000_000))
        let interval = DateInterval(start: start.at, duration: 60)
        let unknown = Event(id: EventID("u1"), at: start.at.addingTimeInterval(10), provider: ProviderID("claude-code"),
                            subject: NodeID("claude-code/session/s1"), kind: .unknown(name: "Elicitation", payload: Data("{}".utf8)))
        var input = HistoryTape.Input(range: .today, interval: interval, start: start)
        input.events = [unknown]
        XCTAssertEqual(HistoryTape.make(input).rows, [], "hidden by default")
        input.showsUnknown = true
        let row = HistoryTape.make(input).rows.first
        XCTAssertEqual(row?.kind, .unknown)
        XCTAssertEqual(row?.title, "Unknown event · Elicitation")
    }
}
