import Foundation

/// The one pure function of the core: the next World and what the runtime must do.
///
/// 1. The event steps every chart instance it reaches, in the order of the routing table in Charts/Router.swift.
/// 2. Edge traffic moves to the time of the event. The Palette runs when a node or an edge came or went.
/// 3. The effects are: persist the event, publish what changed, then the effects of the charts.
///    A notice survives only when Halo may post it (Charts/Notices.swift).
public func reduce(_ world: World, _ event: Event) -> (World, [Effect]) {
    var scope = Scope(world: world)
    scope.world.at = event.at
    let effects = Router.route(event, &scope)
    scope.world.fade(at: event.at)
    var next = scope.world
    var patch = Patch.diff(world, next)
    if Patch.isStructural(patch, world) {
        next.colors = Palette.assign(next.nodes, next.edges, previous: next.colors)
        patch.colors = Patch.updates(world.colors, next.colors)
    }
    let published = effects.compactMap { effect -> WorldPatch? in
        if case .publish(let patch) = effect { patch } else { nil }
    }
    patch = Patch.merge(published, into: patch, next)
    let rest = Notices.keep(effects.filter { if case .publish = $0 { false } else { true } }, event, in: next)
    return (next, [.persist(event), .publish(patch)] + rest)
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

    /// A node or an edge came or went, so the five-color rule may pick again.
    static func isStructural(_ patch: WorldPatch, _ old: World) -> Bool {
        !patch.removedNodes.isEmpty || !patch.removedEdges.isEmpty
            || patch.nodes.contains { old.nodes[$0.id] == nil } || patch.edges.contains { old.edges[$0.id] == nil }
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
