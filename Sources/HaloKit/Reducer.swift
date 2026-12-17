import Foundation

/// The one pure function of the core: the next World and what the runtime must do.
///
/// 1. The event steps every chart instance it reaches, in the order of the routing table in Charts/Router.swift.
/// 2. Edge traffic moves to the time of the event, once a minute. A process whose chart ended leaves the World.
///    The Palette runs when a session came, or a new line joins two sessions of one finish.
/// 3. The effects are: persist the event, publish what changed, then the effects of the charts.
///    A notice survives only when Halo may post it (Charts/Notices.swift).
///
/// The World comes in owned and changes in place. The patch holds the records the event touched, each compared
/// with what it was before (Touched). Only an event that may change anything compares the whole World (Reach).
public func reduce(_ world: consuming World, _ event: Event) -> (World, [Effect]) {
    let past = Past(world, before: event)
    var scope = Scope(world: world)
    scope.touched = past.touched
    scope.world.at = event.at
    let effects = Router.route(event, &scope)
    Fade.run(&scope, since: past.at)
    Leave.run(&scope, after: event)
    var patch = past.patch(of: &scope)
    let published = effects.compactMap { effect -> WorldPatch? in
        if case .publish(let patch) = effect { patch } else { nil }
    }
    patch = Patch.merge(published, into: patch, scope.world)
    let rest = Notices.keep(effects.filter { if case .publish = $0 { false } else { true } }, event, in: scope.world)
    return (scope.world, [.persist(event), .publish(patch)] + rest)
}

/// The records one event changes, each as it was before the event. Nil: the record did not exist.
/// Whoever is about to change a node, an edge or a request saves it here first, once.
struct Touched: Sendable {
    var nodes: [NodeID: Node?] = [:]
    var edges: [EdgeID: Edge?] = [:]
    var permissions: [PermissionID: Permission?] = [:]

    mutating func save(node id: NodeID, from world: World) {
        if nodes.index(forKey: id) == nil { nodes.updateValue(world.nodes[id], forKey: id) }
    }

    mutating func save(edge id: EdgeID, from world: World) {
        if edges.index(forKey: id) == nil { edges.updateValue(world.edges[id], forKey: id) }
    }

    mutating func save(permission id: PermissionID, from world: World) {
        if permissions.index(forKey: id) == nil { permissions.updateValue(world.permissions[id], forKey: id) }
    }

    /// The record a chart instance keeps its state in, before the instance steps. The small tables compare whole.
    mutating func save(_ slot: Slot, from world: World) {
        switch slot {
        case .node(let id): save(node: id, from: world)
        case .permission(let id): save(permission: id, from: world)
        case .message(let edge, _): save(edge: edge, from: world)
        case .usage, .notices, .link, .core, .send, .setup, .hidden, .parked: break
        }
    }

    /// The touched records that differ now, and the ones that are gone, as a patch lists them.
    func fill(_ patch: inout WorldPatch, from world: World) {
        patch.nodes = Self.changed(nodes, world.nodes).sorted { $0.id.raw < $1.id.raw }
        patch.removedNodes = Self.gone(nodes, world.nodes).sorted { $0.raw < $1.raw }
        patch.edges = Self.changed(edges, world.edges).sorted { $0.id.raw < $1.id.raw }
        patch.removedEdges = Self.gone(edges, world.edges).sorted { $0.raw < $1.raw }
        patch.permissions = Self.changed(permissions, world.permissions).sorted { $0.id.raw < $1.id.raw }
        patch.removedPermissions = Self.gone(permissions, world.permissions).sorted { $0.raw < $1.raw }
    }

    static func changed<Key, Value: Equatable>(_ was: [Key: Value?], _ now: [Key: Value]) -> [Value] {
        was.compactMap { key, old in now[key].flatMap { $0 == old ? nil : $0 } }
    }

    static func gone<Key, Value>(_ was: [Key: Value?], _ now: [Key: Value]) -> [Key] {
        was.compactMap { key, old in old != nil && now[key] == nil ? key : nil }
    }

    /// The nodes and edges that the event made.
    func arrivals(in world: World) -> Arrivals {
        Arrivals(nodes: Self.arrived(nodes, world.nodes), edges: Self.arrived(edges, world.edges))
    }

    static func arrived<Key, Value>(_ was: [Key: Value?], _ now: [Key: Value]) -> [Value] {
        was.compactMap { key, old in old == nil ? now[key] : nil }
    }

    /// How many records each table gained. The tables must have grown by exactly that.
    func growth(in world: World) -> Sizes {
        Sizes(
            nodes: Self.growth(nodes, world.nodes), edges: Self.growth(edges, world.edges),
            permissions: Self.growth(permissions, world.permissions)
        )
    }

    static func growth<Key, Value>(_ was: [Key: Value?], _ now: [Key: Value]) -> Int {
        was.reduce(0) { sum, record in sum + (now[record.key] == nil ? 0 : 1) - (record.value == nil ? 0 : 1) }
    }
}

/// Which events change only the records they name, and what those records are.
enum Reach {
    /// The records the event changes before a chart steps, or beside one, each saved as it is now.
    /// Nil for an event that may change anything, such as an intent, an answer or a lifecycle step.
    /// Those are rare, and their patch compares the whole World.
    static func of(_ event: Event, in world: World) -> Touched? {
        guard isLocal(event) else { return nil }
        var touched = Touched()
        touched.name(event, in: world)
        return touched
    }

    static func isLocal(_ event: Event) -> Bool {
        switch event.kind {
        case .intent, .commandEnded, .lifecycle, .providerChanged, .agentNotifies: false
        case .timer(let id): id.chart != Charts.core.id
        default: true
        }
    }

    /// The agent whose calls hold `id`, as Derive.holder finds it: the subject, or an agent it owns.
    /// The scan reads each node in place and looks only at the few that have a call open, so it copies none.
    static func holder(of id: ToolCallID, from subject: NodeID, in world: World) -> NodeID? {
        if world.nodes[subject]?.inFlight.contains(where: { $0.id == id }) == true { return subject }
        let nodes = world.nodes
        for index in nodes.indices where !nodes.values[index].inFlight.isEmpty && nodes.values[index].owner == subject {
            if nodes.values[index].inFlight.contains(where: { $0.id == id }) { return nodes.keys[index] }
        }
        return nil
    }

    static func connection(_ server: String, in project: ProjectID, _ event: Event) -> NodeID {
        NodeID("\(event.provider.raw)/connection/\(server)@\(project.raw)")
    }
}

/// The records an event changes before a chart steps, or beside one: Charts/Derive.swift writes them directly,
/// and the Connection and Artifact charts count the line from the calling agent. Each is named here from the
/// event, the way Derive addresses it. Every chart instance saves itself as it steps (Router.run).
extension Touched {
    mutating func name(_ event: Event, in world: World) {
        switch event.kind {
        case .appeared(let seed): appeared(seed, event, world)
        case .toolStarted(let call): started(call, event, world)
        case .toolEnded(let id, _): ended(id, event, world)
        case .turnEnded: released(event, world)
        case .blocked(.permission(let request)): save(permission: request.id, from: world)
        case .measured: save(node: event.subject, from: world)
        case .linked(let to, let kind, _): save(edge: EdgeID(from: event.subject, to: to, kind: kind), from: world)
        case .messageSent(let end): sent(end, event, world)
        default: break
        }
    }

    mutating func appeared(_ seed: NodeSeed, _ event: Event, _ world: World) {
        save(node: event.subject, from: world)
        guard let owner = seed.owner else { return }
        save(edge: EdgeID(from: owner, to: event.subject, kind: .owns), from: world)
    }

    /// The agent takes the call. Its tool server takes it too, with the line from the caller.
    mutating func started(_ call: ToolCall, _ event: Event, _ world: World) {
        let agent = call.by.flatMap { world.nodes[$0] == nil ? nil : $0 } ?? event.subject
        save(node: agent, from: world)
        guard let server = call.server, let project = world.nodes[agent]?.project else { return }
        let node = Reach.connection(server, in: project, event)
        save(node: node, from: world)
        save(edge: EdgeID(from: call.by ?? event.subject, to: node, kind: .uses), from: world)
    }

    /// The agent that holds the call lets it go. So does its tool server. Each file of the call takes the event,
    /// or becomes an artifact, with a line from the agent.
    mutating func ended(_ id: ToolCallID, _ event: Event, _ world: World) {
        let agent = Reach.holder(of: id, from: event.subject, in: world) ?? event.subject
        save(node: agent, from: world)
        guard let holder = world.nodes[agent], let call = holder.inFlight.first(where: { $0.id == id }) else { return }
        if let server = call.server {
            let node = Reach.connection(server, in: holder.project, event)
            save(node: node, from: world)
            save(edge: EdgeID(from: agent, to: node, kind: .uses), from: world)
        }
        for path in call.paths {
            let artifact = NodeID("\(event.provider.raw)/artifact/\(path)")
            save(node: artifact, from: world)
            save(edge: EdgeID(from: agent, to: artifact, kind: .owns), from: world)
            save(edge: EdgeID(from: agent, to: artifact, kind: .uses), from: world)
        }
    }

    /// A turn that ends with calls still open takes them off each tool server that holds one.
    mutating func released(_ event: Event, _ world: World) {
        let open = Set(world.nodes[event.subject]?.inFlight.map(\.id) ?? [])
        guard !open.isEmpty else { return }
        let nodes = world.nodes
        for index in nodes.indices where nodes.values[index].kind == .connection {
            guard nodes.values[index].inFlight.contains(where: { open.contains($0.id) }) else { continue }
            save(node: nodes.keys[index], from: world)
        }
    }

    mutating func sent(_ end: MessageEnd, _ event: Event, _ world: World) {
        guard let peer = end.peer else { return }
        save(edge: EdgeID(from: event.subject, to: peer, kind: .talks), from: world)
    }
}

/// The nodes and edges that one event made.
struct Arrivals {
    var nodes: [Node]
    var edges: [Edge]

    /// True when the Palette would pick a finish: a session or a teammate came, or a new line puts two sessions
    /// of one finish side by side. Any other change leaves every finish as it is, so the Palette does not run.
    func recolor(_ world: World) -> Bool {
        nodes.contains { Palette.isSession($0.kind) } || edges.contains { clashes($0, in: world) }
    }

    /// Rule 2 of the Palette, for one new line.
    func clashes(_ edge: Edge, in world: World) -> Bool {
        guard let from = Palette.session(of: edge.from, in: world.nodes) else { return false }
        guard let finish = world.colors[from] else { return true }
        if let peer = Palette.peer(edge, world.nodes) { return peer != from && world.colors[peer] == finish }
        guard Palette.isShared(edge, world.nodes) else { return false }
        return Self.users(of: edge.to, in: world).contains { $0 != from && world.colors[$0] == finish }
    }

    /// The sessions with a line into an artifact or a connection. The scan reads each edge in place.
    static func users(of node: NodeID, in world: World) -> Set<NodeID> {
        var users: Set<NodeID> = []
        let edges = world.edges
        for index in edges.indices where edges.values[index].to == node {
            let kind = edges.values[index].kind
            guard kind == .owns || kind == .uses else { continue }
            if let session = Palette.session(of: edges.values[index].from, in: world.nodes) { users.insert(session) }
        }
        return users
    }
}

/// The sizes of the three large tables.
struct Sizes: Equatable {
    var nodes: Int
    var edges: Int
    var permissions: Int

    init(nodes: Int, edges: Int, permissions: Int) {
        self.nodes = nodes
        self.edges = edges
        self.permissions = permissions
    }

    init(of world: borrowing World) {
        self.init(nodes: world.nodes.count, edges: world.edges.count, permissions: world.permissions.count)
    }

    func grown(by growth: Sizes) -> Sizes {
        Sizes(nodes: nodes + growth.nodes, edges: edges + growth.edges, permissions: permissions + growth.permissions)
    }
}

/// What the World was before an event, as much as its patch needs.
struct Past {
    /// The World as it was. With `touched`, its three large tables and its colors are empty: the touched records
    /// stand for the tables, and the colors change only here.
    let world: World
    let touched: Touched?
    let colors: [NodeID: Finish]
    let sizes: Sizes

    var at: Date { world.at }

    init(_ world: borrowing World, before event: Event) {
        touched = Reach.of(event, in: world)
        colors = world.colors
        sizes = Sizes(of: world)
        var kept = copy world
        if touched != nil { _ = kept.takeTables() }
        self.world = kept
    }

    /// The patch of the event, and the new colors when the Palette had to run.
    func patch(of scope: inout Scope) -> WorldPatch {
        guard let touched = scope.touched else { return whole(&scope.world) }
        let tables = scope.world.takeTables()
        var patch = Patch.diff(world, scope.world)
        scope.world.put(tables)
        touched.fill(&patch, from: scope.world)
        recolor(&scope.world, &patch, touched.arrivals(in: scope.world))
        guard Sizes(of: scope.world) == sizes.grown(by: touched.growth(in: scope.world)) else {
            return Patch.whole(scope.world, patch)
        }
        return patch
    }

    private func whole(_ next: inout World) -> WorldPatch {
        var patch = Patch.diff(world, next)
        recolor(&next, &patch, Patch.arrivals(patch, from: world))
        return patch
    }

    private func recolor(_ next: inout World, _ patch: inout WorldPatch, _ arrivals: Arrivals) {
        guard arrivals.recolor(next) else { return }
        next.colors = Palette.assign(next.nodes, next.edges, previous: next.colors)
        patch.colors = Patch.updates(colors, next.colors)
    }
}

/// The three large tables and the colors, out of a World and back, with no copy.
struct Tables {
    var nodes: [NodeID: Node]
    var edges: [EdgeID: Edge]
    var permissions: [PermissionID: Permission]
    var colors: [NodeID: Finish]
}

extension World {
    mutating func takeTables() -> Tables {
        let tables = Tables(nodes: nodes, edges: edges, permissions: permissions, colors: colors)
        nodes = [:]
        edges = [:]
        permissions = [:]
        colors = [:]
        return tables
    }

    mutating func put(_ tables: Tables) {
        nodes = tables.nodes
        edges = tables.edges
        permissions = tables.permissions
        colors = tables.colors
    }
}

/// Edge traffic. Every edge drops the events older than an hour, at the first event of each minute of event time.
enum Fade {
    static let step: TimeInterval = 60

    static func run(_ scope: inout Scope, since last: Date) {
        let now = scope.world.at
        guard minute(last) != minute(now) else { return }
        for id in scope.world.stale(at: now) { scope.touched?.save(edge: id, from: scope.world) }
        scope.world.fade(at: now)
    }

    static func minute(_ date: Date) -> Double {
        (date.timeIntervalSinceReferenceDate / step).rounded(.down)
    }
}

/// A process whose chart ended leaves the World at once, with the line from its owner: the only line a process has.
/// When a store loads, the process nodes that an earlier build left to wait leave too (Proc.isLeftover),
/// and so does every line that lost an end.
enum Leave {
    static func run(_ scope: inout Scope, after event: Event) {
        let loaded = event.lifecycle == .loaded
        let ids = scope.touched.map { Array($0.nodes.keys) } ?? Array(scope.world.nodes.keys)
        for id in ids {
            guard let node = scope.world.nodes[id] else { continue }
            guard Proc.hasLeft(node) || (loaded && Proc.isLeftover(node, at: event.at)) else { continue }
            remove(node, from: &scope)
        }
        if loaded { dropLooseLines(&scope.world) }
    }

    static func remove(_ node: Node, from scope: inout Scope) {
        if let owner = node.owner {
            let line = EdgeID(from: owner, to: node.id, kind: .owns)
            scope.touched?.save(edge: line, from: scope.world)
            scope.world.edges[line] = nil
        }
        scope.world.nodes[node.id] = nil
    }

    static func dropLooseLines(_ world: inout World) {
        let loose = world.edges.values.filter { world.nodes[$0.from] == nil || world.nodes[$0.to] == nil }.map(\.id)
        for id in loose { world.edges[id] = nil }
    }
}

/// What changed between two Worlds, as surfaces apply it.
enum Patch {
    static func diff(_ old: World, _ new: World) -> WorldPatch {
        var patch = WorldPatch(at: new.at)
        patch.nodes = changed(old.nodes, new.nodes).sorted { $0.id.raw < $1.id.raw }
        patch.removedNodes = gone(old.nodes, new.nodes).sorted { $0.raw < $1.raw }
        patch.edges = changed(old.edges, new.edges).sorted { $0.id.raw < $1.id.raw }
        patch.removedEdges = gone(old.edges, new.edges).sorted { $0.raw < $1.raw }
        patch.permissions = changed(old.permissions, new.permissions).sorted { $0.id.raw < $1.id.raw }
        patch.removedPermissions = gone(old.permissions, new.permissions).sorted { $0.raw < $1.raw }
        patch.usage = old.usage == new.usage ? nil : new.usage
        patch.colors = updates(old.colors, new.colors)
        patch.providers = updates(old.providers, new.providers)
        patch.notices = updates(old.notices, new.notices)
        patch.core = old.core == new.core ? nil : new.core
        patch.setup = updates(old.setup, new.setup)
        patch.setupReasons = updates(old.setupReasons, new.setupReasons)
        patch.sends = changed(old.sends, new.sends).sorted { $0.id.raw < $1.id.raw }
        patch.removedSends = gone(old.sends, new.sends).sorted { $0.raw < $1.raw }
        patch.settings = updates(old.settings, new.settings)
        patch.muted = old.muted == new.muted ? nil : new.muted
        patch.hidden = old.hidden == new.hidden ? nil : new.hidden
        patch.parked = old.parked == new.parked ? nil : new.parked
        return patch
    }

    static func changed<Key, Value: Equatable>(_ old: [Key: Value], _ new: [Key: Value]) -> [Value] {
        new.compactMap { old[$0.key] == $0.value ? nil : $0.value }
    }

    /// The entries of `new` that differ from `old`.
    static func updates<Key, Value: Equatable>(_ old: [Key: Value], _ new: [Key: Value]) -> [Key: Value] {
        new.filter { old[$0.key] != $0.value }
    }

    static func gone<Key, Value>(_ old: [Key: Value], _ new: [Key: Value]) -> [Key] {
        old.keys.filter { new[$0] == nil }
    }

    /// The nodes and edges of a whole diff that are new.
    static func arrivals(_ patch: WorldPatch, from old: World) -> Arrivals {
        Arrivals(nodes: patch.nodes.filter { old.nodes[$0.id] == nil }, edges: patch.edges.filter { old.edges[$0.id] == nil })
    }

    /// Hints from the charts join the patch. A chart that publishes nodes asks for the whole World.
    static func merge(_ published: [WorldPatch], into patch: WorldPatch, _ world: World) -> WorldPatch {
        var result = published.contains { !$0.nodes.isEmpty || !$0.edges.isEmpty } ? whole(world, patch) : patch
        for extra in published { result.hints.merge(extra.hints) { _, new in new } }
        return result
    }

    static func whole(_ world: World, _ patch: WorldPatch) -> WorldPatch {
        var result = patch
        result.nodes = world.nodes.values.sorted { $0.id.raw < $1.id.raw }
        result.edges = world.edges.values.sorted { $0.id.raw < $1.id.raw }
        result.permissions = world.permissions.values.sorted { $0.id.raw < $1.id.raw }
        result.usage = world.usage
        result.colors = world.colors
        result.providers = world.providers
        result.notices = world.notices
        result.core = world.core
        result.setup = world.setup
        result.setupReasons = world.setupReasons
        result.sends = world.sends.values.sorted { $0.id.raw < $1.id.raw }
        result.settings = world.settings
        result.muted = world.muted
        result.hidden = world.hidden
        result.parked = world.parked
        return result
    }
}
