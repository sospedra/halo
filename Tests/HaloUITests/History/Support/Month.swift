import Foundation
import HaloKit

/// Thirty days of a busy Mac: 240 events an hour, about the cadence of ten working sessions, on a World of
/// 60 sessions and 240 things they own. Snapshots follow the store's retention: one an hour, then one
/// every 5 minutes in the last day.
enum Month {
    static let end = Date(timeIntervalSince1970: 1_797_336_000)  // 2026-12-15 12:00 UTC
    static let eventsPerHour = 240
    static let sessions = 60
    static let others = 240

    static var start: Date { end.addingTimeInterval(-30 * 24 * 3_600) }
    static var gap: TimeInterval { 3_600 / Double(eventsPerHour) }

    static func hub() -> ArchiveHub {
        let base = world(at: start)
        var events: [Event] = []
        var snapshots: [World] = []
        events.reserveCapacity(30 * 24 * eventsPerHour)
        for hour in 0..<(30 * 24) {
            let slices = hour < 29 * 24 ? 1 : 12
            let perSlice = eventsPerHour / slices
            for slice in 0..<slices {
                let first = hour * eventsPerHour + slice * perSlice
                events += (first..<(first + perSlice)).map(event)
                var snapshot = base
                snapshot.at = start.addingTimeInterval(Double(first + perSlice - 1) * gap)
                snapshots.append(snapshot)
            }
        }
        var live = base
        live.at = events.last?.at ?? end
        return ArchiveHub(events: events, snapshots: snapshots, live: live)
    }

    static func world(at moment: Date) -> World {
        var world = World(at: moment)
        for index in 0..<sessions { world.nodes[session(index)] = node(session: index, moment) }
        for index in 0..<others {
            let owned = node(owned: index, moment)
            world.nodes[owned.id] = owned
            let edge = Edge(from: session(index % sessions), to: owned.id, kind: .owns, last: moment)
            world.edges[edge.id] = edge
        }
        world.colors = Palette.assign(world.nodes, world.edges, previous: [:])
        return world
    }

    static func session(_ index: Int) -> NodeID { NodeID("claude-code/session/\(index)") }

    static func event(_ index: Int) -> Event {
        let call = ToolCall(id: ToolCallID("call-\(index / 2)"), tool: "Bash", verb: .run, summary: "npm test -- --watch=false")
        let kind: EventKind =
            switch index % 4 {
            case 0: .toolStarted(call)
            case 1: .toolEnded(call.id, .ok("42 passed"))
            case 2: .measured(.tokens(TokenCount(input: 400, output: 90, cacheRead: 3_000, cacheWrite: 10)))
            default: .turnStarted(TurnStart(summary: "fix the failing gauge test"))
            }
        return Event(
            id: EventID("month-\(index)"), at: start.addingTimeInterval(Double(index) * gap),
            provider: ProviderID("claude-code"), subject: session(index % sessions), kind: kind
        )
    }

    private static func node(session index: Int, _ moment: Date) -> Node {
        var node = Node(
            id: session(index), kind: .session, provider: ProviderID("claude-code"),
            project: ProjectID("~/code/project-\(index % 7)"), name: "session \(index)", state: "live.working.tool", since: moment
        )
        node.facts.model = "claude-opus-4-5"
        node.facts.folder = "~/code/project-\(index % 7)"
        node.facts.branch = "feature/gauge-\(index)"
        node.facts.tokens = TokenCount(input: 120_000, output: 30_000, cacheRead: 900_000, cacheWrite: 4_000)
        node.facts.cost = Decimal(string: "3.75")
        node.facts.context = 0.42
        node.facts.lines = LineChange(added: 120, removed: 33)
        return node
    }

    private static func node(owned index: Int, _ moment: Date) -> Node {
        let owner = index % sessions
        var node = Node(
            id: NodeID("system/process/\(index)"), kind: index % 3 == 0 ? .artifact : .process, provider: ProviderID("system"),
            owner: session(owner), project: ProjectID("~/code/project-\(owner % 7)"),
            name: "npm run dev \(index)", state: "running", since: moment
        )
        node.facts.pid = Int32(4_000 + index)
        node.facts.ports = [UInt16(3_000 + index % 100)]
        node.facts.path = "~/code/project-\(owner % 7)/notes/\(index).md"
        return node
    }
}
