import Foundation

/// Where a chart instance keeps its state in the World.
enum Slot {
    case node(NodeID)
    case permission(PermissionID)
    case message(EdgeID, hash: String)
    case usage(String)
    case notices(ProviderID)
    case link(ProviderID)
    case core
    case send(EventID)
    case setup(String)
    case hidden(MuteTarget)
    case parked(NodeID)

    var instance: String {
        switch self {
        case .node(let id): id.raw
        case .permission(let id): id.raw
        case .message(let edge, let hash): Msg.instance(edge, hash)
        case .usage(let name): name
        case .notices(let provider), .link(let provider): provider.raw
        case .core: Core.instance
        case .send(let id): id.raw
        case .setup(let key): key
        case .hidden(let target): Hide.instance(target)
        case .parked(let id): id.raw
        }
    }

    /// The state of the instance: nil when it does not exist, empty when it has not started.
    func state(in world: World) -> StatePath? {
        switch self {
        case .node(let id): world.nodes[id]?.state
        case .permission(let id): world.permissions[id]?.state
        case .message(let edge, let hash): world.edges[edge].flatMap { $0.hash == hash ? $0.state : nil }
        case .usage(let name): world.usage.first { $0.name == name }?.state
        case .notices(let provider): world.notices[provider] ?? ""
        case .link(let provider): world.providers[provider] ?? ""
        case .core: world.core
        case .send(let id): world.sends[id]?.state
        case .setup(let key): world.setup[key] ?? ""
        case .hidden(let target): world.hidden[target]
        case .parked(let id): world.parked[id]
        }
    }

    /// Write the new state. A node, a request and a composer message also record when they entered it.
    func write(_ state: StatePath, at: Date, in world: inout World) {
        switch self {
        case .node(let id):
            guard let old = world.nodes[id]?.state, old != state else { return }
            world.nodes[id]?.state = state
            world.nodes[id]?.since = at
        case .permission(let id):
            guard let old = world.permissions[id]?.state, old != state else { return }
            world.permissions[id]?.state = state
            world.permissions[id]?.since = at
        case .message(let edge, _): world.edges[edge]?.state = state
        case .usage(let name):
            if let index = world.usage.firstIndex(where: { $0.name == name }) { world.usage[index].state = state }
        case .notices(let provider): world.notices[provider] = state
        case .link(let provider): world.providers[provider] = state
        case .core: world.core = state
        case .send(let id):
            guard let old = world.sends[id]?.state, old != state else { return }
            world.sends[id]?.state = state
            world.sends[id]?.since = at
        case .setup(let key): world.setup[key] = state
        case .hidden(let target): world.hidden[target] = state
        case .parked(let id): world.parked[id] = state == "left" ? nil : state
        }
    }
}

/// One chart instance that an event reaches. A lazy instance exists before its first event,
/// so that event both starts it and takes a row.
struct Target {
    let chart: Chart<Scope, Event>
    let slot: Slot
    var lazy = false

    static func node(_ id: NodeID, in world: World) -> Target? {
        world.nodes[id].map { Target(chart: chart(for: $0.kind), slot: .node(id)) }
    }

    static func chart(for kind: NodeKind) -> Chart<Scope, Event> {
        switch kind {
        case .session, .subagent, .teammate: Charts.session
        case .process: Charts.process
        case .connection: Charts.connection
        case .artifact: Charts.artifact
        }
    }
}

/// Routes an event to every chart instance it reaches, in order, and returns their effects.
enum Router {
    /// Charts 14 and 15 watch the events of their session first, while it still holds the state it leaves.
    static func route(_ event: Event, _ scope: inout Scope) -> [Effect] {
        run(watchers(event, scope.world), event, &scope) + dispatch(event, &scope)
    }

    static func watchers(_ event: Event, _ world: World) -> [Target] {
        guard !world.hidden.isEmpty || !world.parked.isEmpty else { return [] }
        switch event.kind {
        case .appeared, .turnStarted, .vanished, .ended:
            return [Hide.watcher(of: event.subject, world), Park.watcher(of: event.subject, world)].compactMap { $0 }
        default:
            return []
        }
    }

    static func dispatch(_ event: Event, _ scope: inout Scope) -> [Effect] {
        switch event.kind {
        case .appeared(let seed): Derive.appeared(seed, event, &scope)
        case .toolStarted(let call): Derive.started(call, event, &scope)
        case .toolEnded(let id, _): Derive.ended(id, event, &scope)
        case .turnEnded: Derive.turnEnded(event, &scope)
        case .commandEnded(.decide(let id, .deny), .done): Derive.denied(id, event, &scope)
        case .blocked(let blocker): Derive.blocked(blocker, event, &scope)
        case .measured(let reading): Derive.measured(reading, event, &scope)
        case .linked: Derive.linked(event, &scope)
        case .messageSent(let end): Derive.sent(end, event, &scope)
        case .usageWindow(let window): Derive.window(window, event, &scope)
        case .intent(let intent, _): Intents.route(intent, event, &scope)
        case .lifecycle(.launched): run(targets(event, scope.world), event, &scope) + Park.launched(event, &scope)
        default: run(targets(event, scope.world), event, &scope)
        }
    }

    static func run(_ targets: [Target], _ event: Event, _ scope: inout Scope) -> [Effect] {
        targets.flatMap { run($0, event, &scope) }
    }

    static func run(_ target: Target?, _ event: Event, _ scope: inout Scope) -> [Effect] {
        guard let target, var state = target.slot.state(in: scope.world) else { return [] }
        scope.touched?.save(target.slot, from: scope.world)
        scope.instance = target.slot.instance
        var effects: [Effect] = []
        if state.isEmpty && target.lazy {
            (state, effects) = step(target.chart, from: state, &scope, event)
            target.slot.write(state, at: event.at, in: &scope.world)
        }
        let (next, more) = step(target.chart, from: state, &scope, event)
        target.slot.write(next, at: event.at, in: &scope.world)
        return effects + more
    }

    /// The routing table for events that make no node and no edge.
    static func targets(_ event: Event, _ world: World) -> [Target] {
        let subject = Target.node(event.subject, in: world)
        switch event.kind {
        case .turnStarted: return [subject].compactMap { $0 } + owned(event.subject, .process, world) + sends(of: event.subject, world)
        case .unblocked: return [subject].compactMap { $0 } + asks(world) { $0.node == event.subject }
        case .slept, .exited: return [subject].compactMap { $0 }
        case .vanished: return lineage(of: event.subject, world).compactMap { Target.node($0, in: world) }
        case .ended: return ending(event.subject, world)
        case .messageReceived(let end): return end.peer.map { [message(EdgeID(from: $0, to: event.subject, kind: .talks), end)] } ?? []
        case .messageRefused(let end): return end.peer.map { [message(EdgeID(from: event.subject, to: $0, kind: .talks), end)] } ?? []
        case .providerChanged: return [Target(chart: Charts.providerLink, slot: .link(event.provider), lazy: true)] + asks(world) {
            world.nodes[$0.node]?.provider == event.provider
        }
        case .agentNotifies: return [Target(chart: Charts.notificationOwnership, slot: .notices(event.provider), lazy: true)]
        case .commandEnded(let command, _): return answered(command, world)
        case .lifecycle(let step): return lifecycle(step, event.provider, world)
        case .timer(let id): return [timer(id, world)].compactMap { $0 }
        default: return []
        }
    }

    /// Every turn start asks for its session's processes, so the scan reads each node in place and copies none.
    static func owned(_ owner: NodeID, _ kind: NodeKind, _ world: World) -> [Target] {
        let nodes = world.nodes
        var owned: [NodeID] = []
        for index in nodes.indices where nodes.values[index].kind == kind && nodes.values[index].owner == owner {
            owned.append(nodes.keys[index])
        }
        return owned.sorted { $0.raw < $1.raw }.compactMap { Target.node($0, in: world) }
    }

    static func sends(of node: NodeID, _ world: World) -> [Target] {
        world.sends.values.filter { $0.node == node }.sorted { $0.id.raw < $1.id.raw }
            .map { Target(chart: Charts.chatSend, slot: .send($0.id)) }
    }

    static func asks(_ world: World, where test: (Permission) -> Bool) -> [Target] {
        world.permissions.values.filter(test).sorted { $0.id.raw < $1.id.raw }
            .map { Target(chart: Charts.permission, slot: .permission($0.id)) }
    }

    static func message(_ edge: EdgeID, _ end: MessageEnd) -> Target {
        Target(chart: Charts.message, slot: .message(edge, hash: end.hash))
    }

    /// The agent and every agent it owns, down the tree, the agent first. Its agents ran in its process.
    static func lineage(of node: NodeID, _ world: World) -> [NodeID] {
        var agents: [NodeID] = []
        var queue = [node]
        while let next = queue.popLast() {
            guard world.nodes[next] != nil, !agents.contains(next) else { continue }
            agents.append(next)
            queue += world.nodes.values.filter { $0.owner == next && Names.isAgent($0.kind) }.map(\.id).sorted { $0.raw > $1.raw }
        }
        return agents
    }

    /// An ended agent ends every agent it owns. Then each server it called checks whether every caller ended.
    static func ending(_ node: NodeID, _ world: World) -> [Target] {
        let agents = lineage(of: node, world)
        let servers = Set(world.edges.values.filter { $0.kind == .uses && agents.contains($0.from) }.map(\.to))
            .filter { world.nodes[$0]?.kind == .connection }.sorted { $0.raw < $1.raw }
        return (agents + servers).compactMap { Target.node($0, in: world) }
    }

    static func answered(_ command: Command, _ world: World) -> [Target] {
        switch command {
        case .decide(let id, _): return [Target(chart: Charts.permission, slot: .permission(id))]
        case .deliver(let node, let text):
            let hash = Chat.hash(text)
            return sends(of: node, world).filter { world.sends[EventID($0.slot.instance)]?.hash == hash }
        case .end(let node, _): return Ends.answered(node, world)
        default: return []
        }
    }

    /// Core first, so that requests and ownership see it draining. Then the setup step the event names.
    /// On loaded the requests go first, so Core starts no timer again for a request the restart drops.
    static func lifecycle(_ step: Lifecycle, _ provider: ProviderID, _ world: World) -> [Target] {
        let core = Target(chart: Charts.core, slot: .core, lazy: true)
        switch step {
        case .loaded: return asks(world) { _ in true } + [core]
        case .setupApplied(let id), .setupFailed(let id, _), .setupListed(let id):
            return [core, Target(chart: Charts.setupStep, slot: .setup("\(provider.raw)/\(id)"), lazy: true)]
        case .quitRequested:
            let owners = world.notices.keys.sorted { $0.raw < $1.raw }
                .map { Target(chart: Charts.notificationOwnership, slot: .notices($0)) }
            return [core] + asks(world) { _ in true } + owners
        case .caughtUp: return [core] + Park.all(world)
        default: return [core]
        }
    }

    /// A fired timer goes back to the instance that started it.
    static func timer(_ id: TimerID, _ world: World) -> Target? {
        switch id.chart {
        case Charts.session.id, Charts.process.id, Charts.connection.id, Charts.artifact.id:
            Target.node(NodeID(id.instance), in: world).flatMap { $0.chart.id == id.chart ? $0 : nil }
        case Charts.permission.id: Target(chart: Charts.permission, slot: .permission(PermissionID(id.instance)))
        case Charts.message.id: world.edges.values.first { Msg.instance($0.id, $0.hash ?? "") == id.instance }
            .map { Target(chart: Charts.message, slot: .message($0.id, hash: $0.hash ?? "")) }
        case Charts.usageWindow.id: Target(chart: Charts.usageWindow, slot: .usage(id.instance))
        case Charts.core.id: Target(chart: Charts.core, slot: .core)
        case Charts.chatSend.id: Target(chart: Charts.chatSend, slot: .send(EventID(id.instance)))
        default: nil
        }
    }
}
