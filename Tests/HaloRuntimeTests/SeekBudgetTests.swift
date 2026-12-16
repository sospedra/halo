import Foundation
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

/// R9 budget: `Hub.world(at:)` seeks in 100 ms in the last 24 hours, and in 300 ms before that.
///
/// The log is synthetic: 30 days of 240 events an hour, about the cadence of ten busy sessions, on a
/// World of 300 nodes. Snapshots follow the store's retention: one per hour, then one every 5 minutes in
/// the last day. Each seek lands 1 s before the next snapshot, the worst case of its window.
/// The gate runs this test in release mode.
final class SeekBudgetTests: XCTestCase {
    private let end = Date(timeIntervalSince1970: 1_797_292_800)  // 2026-12-15 00:00 UTC
    private let eventsPerHour = 240
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "halo-seek-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func test_R9_seekMeetsBudgetOnThirtyDays() async throws {
        let store = try SQLiteStore(at: folder.appending(path: "halo.db"))
        try await writeThirtyDays(into: store)
        var parts = Runtime.Parts(reduce: HaloKit.reduce, journal: store, scheduler: ManualScheduler(now: end))
        parts.flushDelay = nil
        let hub = LocalHub(Runtime(parts))

        let recent = try await seek(hub, hoursBack: [0, 6, 23])
        let older = try await seek(hub, hoursBack: [2 * 24, 15 * 24, 29 * 24])
        print("R9 seek, slowest in the last 24 h: \(recent), before: \(older)")
        XCTAssertLessThanOrEqual(recent, .milliseconds(100))
        XCTAssertLessThanOrEqual(older, .milliseconds(300))
    }

    /// Seeks 1 s before each whole hour back from the end, checks each World, and returns the slowest seek.
    private func seek(_ hub: LocalHub, hoursBack: [Int]) async throws -> Duration {
        var slowest = Duration.zero
        for hours in hoursBack {
            let moment = end.addingTimeInterval(-Double(hours) * 3600 - 1)
            var world: World?
            let took = try await ContinuousClock().measure { world = try await hub.world(at: moment) }
            XCTAssertEqual(world?.at, lastEvent(atOrBefore: moment), "seek \(hours) h back")
            slowest = max(slowest, took)
        }
        return slowest
    }

    // MARK: - The synthetic log

    private var start: Date { end.addingTimeInterval(-30 * 24 * 3600) }
    private var gap: TimeInterval { 3600 / Double(eventsPerHour) }

    private func lastEvent(atOrBefore moment: Date) -> Date {
        start.addingTimeInterval((moment.timeIntervalSince(start) / gap).rounded(.down) * gap)
    }

    private func writeThirtyDays(into store: SQLiteStore) async throws {
        let base = Synthetic.world(sessions: 60, others: 240, at: start)
        for hour in 0..<(30 * 24) {
            let slices = hour < 29 * 24 ? 1 : 12
            let perSlice = eventsPerHour / slices
            for slice in 0..<slices {
                let first = hour * eventsPerHour + slice * perSlice
                try await store.append((first..<(first + perSlice)).map(event))
                var world = base
                world.at = start.addingTimeInterval(Double(first + perSlice - 1) * gap)
                try await store.saveSnapshot(world)
            }
        }
    }

    private func event(_ index: Int) -> Event {
        let session = NodeID("claude-code/session/\(index % 60)")
        return Event(
            id: EventID("synthetic-\(index)"), at: start.addingTimeInterval(Double(index) * gap),
            provider: ProviderID("claude-code"), subject: session, kind: Synthetic.kind(index)
        )
    }
}

/// The nodes and events of the synthetic month.
enum Synthetic {
    static func world(sessions: Int, others: Int, at moment: Date) -> World {
        var world = World(at: moment)
        for index in 0..<sessions { world.nodes[NodeID("claude-code/session/\(index)")] = session(index, moment) }
        for index in 0..<others { add(process(index, owner: index % sessions, moment), owning: true, to: &world) }
        return world
    }

    static func kind(_ index: Int) -> EventKind {
        let call = ToolCall(id: ToolCallID("call-\(index / 2)"), tool: "Bash", verb: .run, summary: "npm test -- --watch=false")
        switch index % 4 {
        case 0: return .toolStarted(call)
        case 1: return .toolEnded(call.id, .ok("42 passed"))
        case 2: return .measured(.tokens(TokenCount(input: index * 40, output: index * 9, cacheRead: index * 300, cacheWrite: index)))
        default: return .turnStarted(TurnStart(summary: "fix the failing gauge test"))
        }
    }

    private static func session(_ index: Int, _ moment: Date) -> Node {
        var node = Node(
            id: NodeID("claude-code/session/\(index)"), kind: .session, provider: ProviderID("claude-code"),
            project: ProjectID("/Users/dev/code/project-\(index % 7)"), name: "session \(index)", state: "live.working.tool", since: moment
        )
        node.facts.model = "claude-opus-4-5"
        node.facts.folder = "/Users/dev/code/project-\(index % 7)"
        node.facts.branch = "feature/gauge-\(index)"
        node.facts.tokens = TokenCount(input: 120_000, output: 30_000, cacheRead: 900_000, cacheWrite: 4_000)
        node.facts.cost = Decimal(string: "3.75")
        node.facts.context = 0.42
        node.facts.lines = LineChange(added: 120, removed: 33)
        return node
    }

    private static func process(_ index: Int, owner: Int, _ moment: Date) -> Node {
        var node = Node(
            id: NodeID("system/process/\(index)"), kind: index % 3 == 0 ? .artifact : .process, provider: ProviderID("system"),
            owner: NodeID("claude-code/session/\(owner)"), project: ProjectID("/Users/dev/code/project-\(owner % 7)"),
            name: "npm run dev \(index)", state: "running", since: moment
        )
        node.facts.pid = Int32(4_000 + index)
        node.facts.ports = [UInt16(3_000 + index % 100)]
        node.facts.path = "/Users/dev/code/project-\(owner % 7)/notes/\(index).md"
        return node
    }

    private static func add(_ node: Node, owning: Bool, to world: inout World) {
        world.nodes[node.id] = node
        guard let owner = node.owner, owning else { return }
        let edge = Edge(from: owner, to: node.id, kind: .owns, last: node.since)
        world.edges[edge.id] = edge
    }
}
