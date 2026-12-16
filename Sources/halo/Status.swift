import Foundation
import HaloKit

/// `halo status`: the live sessions with state, wait time and cost. `--json` prints the World.
enum Status {
    static let agents: Set<NodeKind> = [.session, .subagent, .teammate]
    static let liveLooks: Set<NodeLook> = [.thinking, .tool, .needsYou, .idle, .sleeping]

    static func printTable(_ env: Environment) -> Int32 {
        let world: World
        do { world = try env.hub.world() } catch { return HubCall.report(error, env.console) }
        table(world).forEach(env.console.out)
        return 0
    }

    /// The World on one line, in the JSON form of the store and the fixtures.
    static func printWorld(_ env: Environment) -> Int32 {
        let world: World
        do { world = try env.hub.world() } catch { return HubCall.report(error, env.console) }
        guard let data = try? HaloJSON.encoder().encode(world) else { return 1 }
        env.console.out(String(decoding: data, as: UTF8.self))
        return 0
    }

    // MARK: - Table

    /// One row per live agent. Sessions come by name, each followed by its live subagents and teammates.
    static func table(_ world: World) -> [String] {
        let looks = ChartLooks()
        let live = world.nodes.values.filter { agents.contains($0.kind) && liveLooks.contains(looks.look(of: $0)) }
        guard !live.isEmpty else { return ["No live sessions."] }
        let rows = ordered(live).map { row($0, world, looks) }
        return align([["SESSION", "STATE", "WAIT", "COST"]] + rows)
    }

    static func ordered(_ live: [Node]) -> [(node: Node, depth: Int)] {
        let ids = Set(live.map(\.id))
        let byName = live.sorted { ($0.name, $0.id.raw) < ($1.name, $1.id.raw) }
        let tops = byName.filter { node in node.owner.map { !ids.contains($0) } ?? true }
        return tops.flatMap { top in
            [(top, 0)] + byName.filter { $0.owner == top.id }.map { ($0, 1) }
        }
    }

    static func row(_ entry: (node: Node, depth: Int), _ world: World, _ looks: ChartLooks) -> [String] {
        let node = entry.node
        let name = String(repeating: "  ", count: entry.depth) + node.name
        return [name, state(node, looks.look(of: node)), wait(world.at.timeIntervalSince(node.since)), cost(node.facts.cost)]
    }

    static func state(_ node: Node, _ look: NodeLook) -> String {
        switch look {
        case .needsYou: "needs you"
        case .tool: node.facts.tool.map { "running \($0.tool)" } ?? "running a tool"
        case .thinking: "working"
        case .sleeping: "sleeping"
        default: "idle"
        }
    }

    /// 45s, 2m 05s, 1h 05m.
    static func wait(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        if hours > 0 { return "\(hours)h " + String(format: "%02dm", minutes) }
        if minutes > 0 { return "\(minutes)m " + String(format: "%02ds", rest) }
        return "\(rest)s"
    }

    static func cost(_ value: Decimal?) -> String {
        guard let value else { return "-" }
        return "$" + String(format: "%.2f", NSDecimalNumber(decimal: value).doubleValue)
    }

    /// Pads every column but the last to its widest cell.
    static func align(_ rows: [[String]]) -> [String] {
        let widths = rows.first.map { header in header.indices.map { column in rows.map { $0[column].count }.max() ?? 0 } } ?? []
        return rows.map { cells in
            cells.enumerated().map { column, cell in
                column == cells.count - 1 ? cell : cell.padding(toLength: widths[column] + 2, withPad: " ", startingAt: 0)
            }.joined()
        }
    }
}

/// What a command prints when the hub does not answer.
enum HubCall {
    static func report(_ error: HubError, _ console: Console) -> Int32 {
        switch error {
        case .notRunning: console.err("Halo is not running. Start it with: halo")
        case .noAnswer: console.err("Halo did not answer on hub.sock. Restart it, then try again.")
        case .refused(let reason): console.err("Halo refused: \(reason)")
        }
        return 1
    }

    /// Sends one intent and prints the outcome. `done` is the line for an accepted intent.
    static func send(_ intent: Intent, _ env: Environment, done: String) -> Int32 {
        let result: IntentResult
        do { result = try env.hub.send(intent) } catch { return report(error, env.console) }
        switch result {
        case .accepted:
            env.console.out(done)
            return 0
        case .refused(let reason):
            env.console.err("Halo refused: \(reason)")
            return 1
        }
    }
}
