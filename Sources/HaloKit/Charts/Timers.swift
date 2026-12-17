import Foundation

/// Timers after a restart. The runtime keeps no timer across a restart, so on `lifecycle(.loaded)`
/// every instance in a state with `after` rows, every sleeping session and every plan window starts its timer again,
/// with the time left from when it entered that state.
enum Timers {
    static func rearm(_ world: World, at now: Date) -> [Effect] {
        nodes(world, now) + asks(world, now) + messages(world, now) + sends(world, now) + windows(world, now)
    }

    static func left(_ chart: Chart<Scope, Event>, _ state: StatePath, _ instance: String, since: Date, _ now: Date) -> [Effect] {
        Interpreter(chart: chart).rearm(state, instance: instance, elapsed: .span(now.timeIntervalSince(since)))
    }

    /// A process node that leaves the World with this load gets no timer (Proc.isLeftover).
    static func nodes(_ world: World, _ now: Date) -> [Effect] {
        world.nodes.values.filter { !Proc.isLeftover($0, at: now) }.sorted { $0.id.raw < $1.id.raw }.flatMap { node in
            let wake = node.facts.wake.map {
                [Effect.startTimer(Session.timer(node.id.raw, "wake"), .span($0.at.timeIntervalSince(now) + Session.wakeGrace))]
            } ?? []
            return left(Target.chart(for: node.kind), node.state, node.id.raw, since: node.since, now) + wake
        }
    }

    static func asks(_ world: World, _ now: Date) -> [Effect] {
        world.permissions.values.sorted { $0.id.raw < $1.id.raw }.flatMap {
            left(Charts.permission, $0.state, $0.id.raw, since: $0.since, now)
        }
    }

    /// A message entered its state at the edge's last event, near enough for timers of 10 s and 10 min.
    static func messages(_ world: World, _ now: Date) -> [Effect] {
        world.edges.values.filter { $0.hash != nil }.sorted { $0.id.raw < $1.id.raw }.flatMap {
            left(Charts.message, $0.state, Msg.instance($0.id, $0.hash ?? ""), since: $0.last, now)
        }
    }

    static func sends(_ world: World, _ now: Date) -> [Effect] {
        world.sends.values.sorted { $0.id.raw < $1.id.raw }.flatMap {
            left(Charts.chatSend, $0.state, $0.id.raw, since: $0.since, now)
        }
    }

    static func windows(_ world: World, _ now: Date) -> [Effect] {
        world.usage.compactMap { window in
            window.resetsAt.flatMap { $0 > now ? .startTimer(Usage.timer(window.name), .span($0.timeIntervalSince(now))) : nil }
        }
    }
}
