import HaloKit
import XCTest

/// Shared values and helpers for the chart and reducer tests. No clock: every time is `t0` plus seconds.
enum Kit {
    static let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static let claude = ProviderID("claude-code")
    static let halo = ProviderID("halo")
    static let lantern = ProjectID("/Users/dev/code/lantern")
    static let s1 = NodeID("claude-code/session/s1")
    static let s2 = NodeID("claude-code/session/s2")
    static let sub = NodeID("claude-code/subagent/a1")

    static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    static func event(
        _ kind: EventKind, _ subject: NodeID = s1, at seconds: TimeInterval = 0,
        provider: ProviderID = claude, id: String = "e1"
    ) -> Event {
        Event(id: EventID(id), at: at(seconds), provider: provider, subject: subject, kind: kind)
    }

    static func node(
        _ id: NodeID = s1, _ kind: NodeKind = .session, state: StatePath,
        owner: NodeID? = nil, name: String = "web-perf"
    ) -> Node {
        Node(id: id, kind: kind, provider: claude, owner: owner, project: lantern, name: name, state: state, since: t0)
    }

    static func world(_ nodes: Node...) -> World {
        var world = World(at: t0)
        for node in nodes { world.nodes[node.id] = node }
        return world
    }

    static func call(_ id: String, _ tool: String = "Bash", _ verb: ToolVerb = .run, _ summary: String = "swift build",
                     server: String? = nil, paths: [String] = [], by: NodeID? = nil, lines: LineChange? = nil) -> ToolCall {
        ToolCall(id: ToolCallID(id), tool: tool, verb: verb, summary: summary, server: server, paths: paths, by: by, lines: lines)
    }

    static func intent(_ intent: Intent, at seconds: TimeInterval = 0, id: String = "i1", subject: NodeID = s1) -> Event {
        event(.intent(intent, from: SurfaceID("window")), subject, at: seconds, provider: halo, id: id)
    }

    /// One step of a chart. The step result plus the World its actions left.
    static func step(
        _ chart: Chart<Scope, Event>, _ instance: String, from state: StatePath,
        in world: World, _ event: Event, call: ToolCall? = nil
    ) -> (state: StatePath, effects: [Effect], world: World) {
        var scope = Scope(world: world, instance: instance, call: call)
        let (next, effects) = HaloKit.step(chart, from: state, &scope, event)
        return (next, effects, scope.world)
    }

    /// The timer an `after` row of a chart starts, as it comes back when it fires.
    static func afterTimer(_ chart: Chart<Scope, Event>, _ instance: String, _ state: StatePath) -> TimerID {
        TimerID(chart: chart.id, instance: instance, name: "after:\(state):0")
    }
}

extension Array where Element == Effect {
    var notices: [Notice] {
        compactMap { if case .notify(let notice) = $0 { notice } else { nil } }
    }

    var retracted: [NoticeID] {
        compactMap { if case .retract(let id) = $0 { id } else { nil } }
    }

    var commands: [Command] {
        compactMap { if case .command(_, let command) = $0 { command } else { nil } }
    }

    var started: [TimerID: Duration] {
        reduce(into: [:]) { result, effect in
            if case .startTimer(let id, let span) = effect { result[id] = span }
        }
    }

    var cancelled: [TimerID] {
        compactMap { if case .cancelTimer(let id) = $0 { id } else { nil } }
    }

    var patches: [WorldPatch] {
        compactMap { if case .publish(let patch) = $0 { patch } else { nil } }
    }
}
