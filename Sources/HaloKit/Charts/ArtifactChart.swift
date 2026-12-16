import Foundation

extension Charts {
    /// Chart 5. One instance per written file. The instance is the node ID.
    /// The reducer makes the node when a written path passes the filter, and sets `Scope.call` to the ended call.
    /// A file found missing, when selected or at the hourly sweep, arrives as `vanished` on the artifact.
    public static let artifact = Chart<Scope, Event>(id: "artifact", initial: "fresh", states: [
        "fresh": Row(on: [
            "toolEnded": [Go(to: "fresh", when: Art.written), Go(when: Art.readByOther, run: [Art.read])],
            "vanished": [Go(to: "missing")],
        ], after: [(.seconds(600), Go(to: "settled"))], entry: [Art.write]),
        "settled": Row(on: [
            "toolEnded": [Go(to: "fresh", when: Art.written), Go(to: "settled", when: Art.readByOther, run: [Art.read])],
            "vanished": [Go(to: "missing")],
        ], after: [(.seconds(Art.keep), Go(to: "gone"))]),
        "missing": Row(after: [(.seconds(Art.keep), Go(to: "gone"))]),
        "gone": Row(isFinal: true),
    ])
}

/// The guards and actions of chart 5.
enum Art {
    static let keep: Int64 = 24 * 3600

    static func agent(_ scope: Scope, _ event: Event) -> NodeID { scope.call?.by ?? event.subject }

    static func succeeded(_ event: Event, _ verb: ToolVerb, _ scope: Scope) -> Bool {
        guard case .ok? = event.toolOutcome else { return false }
        return scope.call?.verb == verb
    }

    static let written: Test = { scope, event in succeeded(event, .write, scope) }

    /// A successful read by a session other than the one that owns the file.
    static let readByOther: Test = { scope, event in
        guard succeeded(event, .read, scope), let owner = scope.node?.owner else { return false }
        return scope.world.root(of: agent(scope, event)) != scope.world.root(of: owner)
    }

    /// The writer's line counts one more write: `owns` from the owner, `uses` from another agent.
    static let write: Act = { scope, event in
        let writer = agent(scope, event)
        let kind: EdgeKind = writer == scope.node?.owner ? .owns : .uses
        scope.world.bump(scope.world.link(writer, scope.id, kind, at: event.at), at: event.at)
        return []
    }

    static let read: Act = { scope, event in
        scope.world.bump(scope.world.link(agent(scope, event), scope.id, .uses, at: event.at), at: event.at)
        return []
    }
}
