#if HALO_BENCH
import Foundation
import HaloKit

/// The cost of one reduce in a World of 1,000 nodes, on the events of a busy day: turns, tool calls of the session
/// and of a subagent, status line readings, files, tool servers, and one process per turn that starts, reports
/// and exits. Every name is made up.
@MainActor enum ReduceProbe {
    typealias Result = BenchProbe.Result

    nonisolated static let sessions = 50
    static let rounds = 600
    static let warmUp = 600
    /// Chart 10 sweeps the World once an hour. Here a sweep follows every 100 turns, outside the samples.
    static let sweepEvery = 100

    static func run(_ context: BenchProbe.Context) async throws -> [Result] {
        var world = live(SyntheticGraph.world(sessions: sessions))
        let before = world.nodes.count
        var script = Script()
        var samples: [Double] = []
        var largest = before
        for round in 0..<rounds {
            for event in script.turn(round) { samples.append(time(event, on: &world)) }
            largest = max(largest, world.nodes.count)
            if round % sweepEvery == sweepEvery - 1 { _ = time(script.sweep(), on: &world) }
        }
        let measured = Array(samples.dropFirst(warmUp))
        let detail = "\(measured.count) reduces in a World of \(before) to \(largest) nodes, " + Measure.summary(measured)
            + String(format: ", p95 %.3f ms", Measure.percentile(measured, 0.95))
        return [Result(name: "reduce-cost", value: Measure.percentile(measured, 0.99), detail: detail)]
    }

    /// The World with chart 10 live, as after a launch.
    private static func live(_ world: World) -> World {
        var script = Script()
        return [Lifecycle.launched, .loaded, .caughtUp].reduce(world) { reduce($0, script.event(.lifecycle($1), NodeID("halo/core"), "halo")).0 }
    }

    /// One reduce, as the runtime runs it: the loop gives its World away and takes the next one back.
    private static func time(_ event: Event, on world: inout World) -> Double {
        let taken = world
        world = World(at: taken.at)
        let start = ContinuousClock.now
        let (next, _) = reduce(consume taken, event)
        let took = Measure.milliseconds(ContinuousClock.now - start)
        world = next
        return took
    }

    /// The events of the probe, 50 ms apart. A turn takes one session of the synthetic graph in turn.
    struct Script {
        static let base = SyntheticGraph.at.addingTimeInterval(60)
        static let beat: TimeInterval = 0.05
        private var count = 0

        mutating func event(_ kind: EventKind, _ subject: NodeID, _ provider: String = "fixture") -> Event {
            count += 1
            let at = Self.base.addingTimeInterval(Double(count) * Self.beat)
            return Event(id: EventID("bench/\(count)"), at: at, provider: ProviderID(provider), subject: subject, kind: kind)
        }

        mutating func sweep() -> Event {
            event(.timer(TimerID(chart: "core", instance: "core", name: "sweep")), NodeID("halo/core"), "halo")
        }

        /// One turn: a Bash call whose process starts, reports and exits, a status line run, a written file,
        /// a search by a subagent, and now and then a call to a tool server.
        mutating func turn(_ round: Int) -> [Event] {
            let session = NodeID("session/\(round % ReduceProbe.sessions)")
            let folder = "/Users/dev/code/project-\(round % ReduceProbe.sessions % 8)"
            let bash = ToolCall(id: ToolCallID("bash-\(round)"), tool: "Bash", verb: .run, summary: "swift test")
            let file = "\(folder)/notes-\(round % 20).md"
            let write = ToolCall(id: ToolCallID("write-\(round)"), tool: "Write", verb: .write, summary: file, paths: [file])
            let helper = NodeID("\(session.raw)/\(round % 4 * 5)")
            let search = ToolCall(id: ToolCallID("grep-\(round)"), tool: "Grep", verb: .search, summary: "TODO", by: helper)
            var events = [
                event(.turnStarted(TurnStart(summary: "Run the checks")), session),
                event(.toolStarted(bash), session),
            ]
            events += process(round, of: session, in: folder)
            events += statusLine(round, session)
            events += [
                event(.toolEnded(bash.id, .ok("passed")), session),
                event(.toolStarted(write), session),
                event(.toolEnded(write.id, .ok("written")), session),
                event(.toolStarted(search), session),
                event(.toolEnded(search.id, .ok("3 lines")), session),
            ]
            if round % 5 == 0 { events += serverCall(round, session) }
            events.append(event(.turnEnded(.ok), session))
            return events
        }

        /// The events the process feed sends for one job, then the timer its node started when it exited well.
        private mutating func process(_ round: Int, of session: NodeID, in folder: String) -> [Event] {
            let pid = Int32(70_000 + round)
            let id = NodeID("system/process/\(pid)")
            let seed = NodeSeed(kind: .process, project: ProjectID(folder), owner: session, hints: NameHints(prompt: "swift test"))
            let status: Int32 = [9: 1, 8: 143][round % 10] ?? 0
            var events = [
                event(.appeared(seed), id, "system"),
                event(.measured(.pid(pid)), id, "system"),
                event(.measured(.folder(folder)), id, "system"),
                event(.measured(.title("swift-test")), id, "system"),
            ]
            if round % 4 == 0 { events.append(event(.measured(.ports([UInt16(4_000 + round % 500)])), id, "system")) }
            events.append(event(.exited(status: status), id, "system"))
            events.append(event(.timer(TimerID(chart: "process", instance: id.raw, name: "after:exited.ok:0")), id, "halo"))
            return events
        }

        private mutating func statusLine(_ round: Int, _ session: NodeID) -> [Event] {
            [
                event(.measured(.context(Double(round % 90) / 100)), session),
                event(.measured(.cost(Decimal(round) / 100)), session),
                event(.measured(.tokens(TokenCount(input: 1_200, output: 300))), session),
            ]
        }

        private mutating func serverCall(_ round: Int, _ session: NodeID) -> [Event] {
            let call = ToolCall(id: ToolCallID("server-\(round)"), tool: "mcp__tracker__list", verb: .call, summary: "open items", server: "tracker")
            return [event(.toolStarted(call), session), event(.toolEnded(call.id, .ok("4 items")), session)]
        }
    }
}
#endif
