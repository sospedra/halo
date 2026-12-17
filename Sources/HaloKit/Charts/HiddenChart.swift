import Foundation

extension Charts {
    /// Chart 14. One instance per hidden node or project. The instance names its target.
    /// A hidden session whose process comes back is announced: the window shows a banner for it.
    /// Keep hidden is a second hide of the same session. Unhide removes the instance, so it has no row.
    public static let hidden = Chart<Scope, Event>(id: "hidden", initial: "quiet", states: [
        "quiet": Row(on: [
            "appeared": [Go(to: "announced", when: Hide.wakes)],
            "turnStarted": [Go(to: "announced", when: Hide.wakes)],
        ]),
        "announced": Row(on: [
            "intent": [Go(to: "kept", when: Hide.keeps)],
            "vanished": [Go(to: "quiet")],
            "ended": [Go(to: "quiet")],
        ]),
        "kept": Row(),
    ])
}

/// The guards of chart 14, and what a hide intent does.
enum Hide {
    static func instance(_ target: MuteTarget) -> String {
        switch target {
        case .node(let id): "node:\(id.raw)"
        case .project(let id): "project:\(id.raw)"
        }
    }

    static func target(_ target: MuteTarget) -> Target {
        Target(chart: Charts.hidden, slot: .hidden(target), lazy: true)
    }

    /// The instance of a hidden node, for the events of that node.
    static func watcher(of node: NodeID, _ world: World) -> Target? {
        world.hidden[.node(node)] == nil ? nil : target(.node(node))
    }

    /// The chart steps before the session does, so a session that rests here is one that comes back.
    static let wakes: Test = { scope, event in
        guard let node = scope.world.nodes[event.subject] else { return false }
        return node.kind == .session && Session.rests(node)
    }

    static let keeps: Test = { scope, event in
        guard case .hide(let target, true)? = event.intent else { return false }
        return instance(target) == scope.instance
    }

    /// Unhide removes the instance. Hide starts it, and a hide of an announced session keeps it hidden for good.
    static func set(_ target: MuteTarget, _ on: Bool, _ event: Event, _ scope: inout Scope) -> [Effect] {
        guard on else {
            scope.world.hidden[target] = nil
            return []
        }
        if scope.world.hidden[target] == nil { scope.world.hidden[target] = "" }
        return Router.run(Hide.target(target), event, &scope)
    }
}

extension World {
    /// True when the node, the session at the top of its owners, or its project is hidden.
    /// A hidden node shows on no surface: not on the graph, not in the menu bar list, not in a notice.
    public func isHidden(_ id: NodeID) -> Bool {
        guard !hidden.isEmpty else { return false }
        if hidden[.node(id)] != nil || hidden[.node(root(of: id))] != nil { return true }
        return nodes[id].map { hidden[.project($0.project)] != nil } ?? false
    }

    /// The hidden sessions that came back and wait for Keep hidden or Unhide, in id order.
    public var hiddenAwake: [NodeID] {
        hidden.compactMap { target, state -> NodeID? in
            guard case .node(let id) = target, state == "announced" else { return nil }
            return id
        }
        .sorted { $0.raw < $1.raw }
    }
}
