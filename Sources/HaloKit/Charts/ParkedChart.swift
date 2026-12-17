import Foundation

extension Charts {
    /// Chart 15. One instance per session that may resume at the next launch. The instance is the node ID.
    /// At launch every live session of the restored World is a suspect: Halo last saw it running.
    /// A suspect that vanishes before the first scan ends died while Halo was off, so it is parked.
    /// A parked session that still runs when the first scan ends leaves the list.
    /// When the first scan ends, the setting "sessions.resumeAtLaunch" decides: `ask` keeps the parked
    /// sessions for the sheet, `always` resumes them, `never` forgets them.
    public static let parked = Chart<Scope, Event>(id: "parked", initial: "suspect", states: [
        "suspect": Row(on: [
            "intent": [Go(to: "parked", when: Park.parks)],
            "vanished": [Go(to: "parked")],
            "lifecycle": [Go(to: "left", when: Core.on(.caughtUp))],
        ]),
        "parked": Row(on: [
            "lifecycle": [
                Go(to: "left", when: Park.stillRuns),
                Go(to: "left", when: Park.resumesAlone, run: [Park.resume]),
                Go(to: "left", when: Park.forgets),
            ],
            "intent": [
                Go(to: "left", when: Park.ticked, run: [Park.resume]),
                Go(to: "left", when: Park.answered),
            ],
            "appeared": [Go(to: "left", when: Park.rests)],
            "turnStarted": [Go(to: "left", when: Park.rests)],
        ]),
        "left": Row(isFinal: true),
    ])
}

/// The setting that chart 15 reads when the first scan ends: "ask" (the default), "always" or "never".
public enum ResumeAtLaunch {
    public static let key = "sessions.resumeAtLaunch"
}

/// The guards and actions of chart 15, and what the park intent and a launch do.
enum Park {
    static let key = ResumeAtLaunch.key

    static func target(_ node: NodeID) -> Target {
        Target(chart: Charts.parked, slot: .parked(node), lazy: true)
    }

    /// The instance of a session that has one, for the events of that session.
    static func watcher(of node: NodeID, _ world: World) -> Target? {
        world.parked[node] == nil ? nil : target(node)
    }

    static func all(_ world: World) -> [Target] {
        world.parked.keys.sorted { $0.raw < $1.raw }.map(target)
    }

    // MARK: Guards

    static let parks: Test = { _, event in event.intent == .park }

    static let ticked: Test = { scope, event in
        guard case .resumeParked(let nodes)? = event.intent else { return false }
        return nodes.contains(scope.id)
    }

    static let answered: Test = { _, event in
        if case .resumeParked? = event.intent { true } else { false }
    }

    /// The first scan ended and the session still runs: its end never came, so there is nothing to resume.
    static let stillRuns: Test = { scope, event in
        event.lifecycle == .caughtUp && (scope.node.map(Session.isLive) ?? false)
    }

    /// A hidden session never resumes without a tick, so `always` forgets it.
    static let resumesAlone: Test = { scope, event in
        event.lifecycle == .caughtUp && scope.text(key) == "always" && !scope.world.isHidden(scope.id)
    }

    static let forgets: Test = { scope, event in
        event.lifecycle == .caughtUp && ["always", "never"].contains(scope.text(key) ?? "")
    }

    /// The chart steps before the session does. A parked session that rests and takes a turn was resumed elsewhere.
    static let rests: Test = { scope, _ in scope.node.map(Session.rests) ?? false }

    // MARK: Actions

    static let resume: Act = { scope, _ in Intents.command(scope.id, .resume(scope.id, prompt: nil), scope.world) }

    // MARK: Events

    /// A launch. Every session that the restored World holds as live becomes a suspect.
    static func launched(_ event: Event, _ scope: inout Scope) -> [Effect] {
        let live = Ends.liveSessions(scope.world).filter { scope.world.parked[$0] == nil }
        for node in live { scope.world.parked[node] = "" }
        return Router.run(live.map(target), event, &scope)
    }

    /// The park intent: every live session with a known process ends, and is parked.
    static func parkAll(_ event: Event, _ scope: inout Scope) -> [Effect] {
        let sessions = Ends.liveSessions(scope.world).filter { scope.world.canEnd($0) }
        let commands = sessions.flatMap { Ends.command($0, scope.world) }
        for node in sessions where scope.world.parked[node] == nil { scope.world.parked[node] = "" }
        return commands + Router.run(sessions.map(target), event, &scope)
    }
}

/// How a session ends: one command to provider "system" with the session's process and the processes it started.
enum Ends {
    static let system = ProviderID("system")

    /// The sessions with a running process, as the World holds them, in id order.
    static func liveSessions(_ world: World) -> [NodeID] {
        world.nodes.values.filter { $0.kind == .session && $0.owner == nil && Session.isLive($0) }
            .map(\.id).sorted { $0.raw < $1.raw }
    }

    static func command(_ session: NodeID, _ world: World) -> [Effect] {
        guard world.canEnd(session) else { return [] }
        return [.command(system, .end(session, marks(of: session, in: world)))]
    }

    /// The session's own process first, then each running process that the session or one of its agents owns.
    static func marks(of session: NodeID, in world: World) -> [ProcessMark] {
        let own = world.nodes[session].flatMap { node in
            node.facts.pid.map { ProcessMark(pid: $0, seen: node.since, isAgent: true) }
        }
        let started = world.nodes.values
            .filter { $0.kind == .process && isRunning($0) && world.root(of: $0.id) == session }
            .sorted { $0.id.raw < $1.id.raw }
            .compactMap { node in node.facts.pid.map { ProcessMark(pid: $0, seen: node.since) } }
        return [own].compactMap { $0 } + started
    }

    /// A process in a state of chart 3 where it still runs.
    static func isRunning(_ process: Node) -> Bool {
        process.state == "running" || process.state == "listening"
    }

    static let done: Test = { _, event in
        if case (.end, .done)? = event.answer { true } else { false }
    }

    /// The sessions and agents that the answer to an end command reaches.
    static func answered(_ session: NodeID, _ world: World) -> [Target] {
        Router.lineage(of: session, world).compactMap { Target.node($0, in: world) }
    }
}

extension World {
    /// True for a live session whose process Halo knows. Only such a session can end from Halo.
    public func canEnd(_ id: NodeID) -> Bool {
        guard let node = nodes[id], node.kind == .session, node.owner == nil else { return false }
        return Session.isLive(node) && node.facts.pid != nil
    }

    /// The sessions with a running process, in id order. A quit asks while there is one.
    public var liveSessions: [NodeID] { Ends.liveSessions(self) }

    /// The parked sessions that the launch sheet offers, in name order.
    public var parkedSessions: [NodeID] {
        parked.filter { $0.value == "parked" }.compactMap { nodes[$0.key] }
            .sorted { ($0.name, $0.id.raw) < ($1.name, $1.id.raw) }.map(\.id)
    }

    /// The live sessions with the process of each, for the check at launch that each still runs.
    public var runningSessions: [(node: NodeID, process: ProcessMark)] {
        Ends.liveSessions(self).compactMap { id in
            Ends.marks(of: id, in: self).first { $0.isAgent }.map { (id, $0) }
        }
    }
}
