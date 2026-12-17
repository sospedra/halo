import Foundation

/// The events that make or change structure before their charts step: nodes, hints, calls in flight and edges.
/// A provider reports tool calls only. Connection and artifact nodes are derived here.
enum Derive {
    static func appeared(_ seed: NodeSeed, _ event: Event, _ scope: inout Scope) -> [Effect] {
        let id = event.subject
        if scope.world.nodes[id] == nil {
            var node = Node(id: id, kind: seed.kind, provider: event.provider, owner: seed.owner,
                            project: seed.project, name: "", state: "", since: event.at)
            node.hints = seed.hints
            scope.world.nodes[id] = node
            if let owner = seed.owner, scope.world.nodes[owner] != nil {
                scope.world.count(Edge(from: owner, to: id, kind: .owns, last: event.at))
            }
        } else {
            scope.world.nodes[id]?.hints.merge(seed.hints)
        }
        Names.rename(id, &scope.world)
        return Router.run(Target.node(id, in: scope.world), event, &scope)
    }

    /// The call is in flight on its agent: the subagent it names, or the subject.
    static func started(_ call: ToolCall, _ event: Event, _ scope: inout Scope) -> [Effect] {
        let agent = call.by.flatMap { scope.world.nodes[$0] == nil ? nil : $0 } ?? event.subject
        guard let project = scope.world.nodes[agent]?.project else { return [] }
        scope.world.nodes[agent]?.inFlight.append(call)
        let effects = Router.run(Target.node(agent, in: scope.world), event, &scope)
        guard let server = call.server else { return effects }
        let id = NodeID("\(event.provider.raw)/connection/\(server)@\(project.raw)")
        if scope.world.nodes[id] == nil {
            scope.world.nodes[id] = Node(id: id, kind: .connection, provider: event.provider, project: project,
                                         name: server, state: "", since: event.at)
        }
        scope.world.nodes[id]?.inFlight.append(call)
        return effects + Router.run(Target.node(id, in: scope.world), event, &scope)
    }

    /// The call leaves flight. Its agent, its request, its server and the files it touched each take the event.
    static func ended(_ id: ToolCallID, _ event: Event, _ scope: inout Scope) -> [Effect] {
        let agent = holder(of: id, from: event.subject, in: scope.world) ?? event.subject
        var call = scope.world.nodes[agent]?.inFlight.first { $0.id == id }
        call?.by = agent
        scope.world.nodes[agent]?.inFlight.removeAll { $0.id == id }
        scope.call = call
        defer { scope.call = nil }
        var effects = Router.run(Target.node(agent, in: scope.world), event, &scope)
        effects += Router.run(Router.asks(scope.world) { $0.call.id == id }, event, &scope)
        guard let call else { return effects }
        if let server = call.server, let project = scope.world.nodes[agent]?.project {
            let node = NodeID("\(event.provider.raw)/connection/\(server)@\(project.raw)")
            scope.world.nodes[node]?.inFlight.removeAll { $0.id == id }
            effects += Router.run(Target.node(node, in: scope.world), event, &scope)
        }
        guard case .ok = event.toolOutcome else { return effects }
        return effects + call.paths.flatMap { touched($0, event, &scope) }
    }

    /// The turn ends every call still open on its agent. A call stopped with Esc gets no toolEnded,
    /// so each server that holds one lets it go too.
    static func turnEnded(_ event: Event, _ scope: inout Scope) -> [Effect] {
        let open = scope.world.nodes[event.subject]?.inFlight.map(\.id) ?? []
        let effects = Router.run(Target.node(event.subject, in: scope.world), event, &scope)
        return effects + release(open, event, &scope)
    }

    /// A call the person denied in Halo never runs, so it gets no toolEnded. Once the agent has the answer,
    /// the call leaves its agent and its server.
    static func denied(_ id: PermissionID, _ event: Event, _ scope: inout Scope) -> [Effect] {
        let effects = Router.run(Target(chart: Charts.permission, slot: .permission(id)), event, &scope)
        guard let asked = scope.world.permissions[id] else { return effects }
        let agent = holder(of: asked.call.id, from: asked.node, in: scope.world) ?? asked.node
        scope.world.nodes[agent]?.inFlight.removeAll { $0.id == asked.call.id }
        return effects + release([asked.call.id], event, &scope)
    }

    /// Each server that holds one of the calls lets it go and takes the event.
    static func release(_ calls: [ToolCallID], _ event: Event, _ scope: inout Scope) -> [Effect] {
        let ids = Set(calls)
        guard !ids.isEmpty else { return [] }
        let servers = scope.world.nodes.values.filter { $0.kind == .connection && $0.inFlight.contains { ids.contains($0.id) } }
            .map(\.id).sorted { $0.raw < $1.raw }
        var effects: [Effect] = []
        for server in servers {
            scope.world.nodes[server]?.inFlight.removeAll { ids.contains($0.id) }
            effects += Router.run(Target.node(server, in: scope.world), event, &scope)
        }
        return effects
    }

    /// The agent whose calls hold `id`: the subject, or an agent it owns.
    static func holder(of id: ToolCallID, from subject: NodeID, in world: World) -> NodeID? {
        if world.nodes[subject]?.inFlight.contains(where: { $0.id == id }) == true { return subject }
        return world.nodes.values.first { $0.owner == subject && $0.inFlight.contains { $0.id == id } }?.id
    }

    /// A file a call read or wrote. A known artifact takes the event. Otherwise the touch is recorded,
    /// and a write that passes the filter makes a new artifact owned by the writer.
    static func touched(_ path: String, _ event: Event, _ scope: inout Scope) -> [Effect] {
        guard let call = scope.call, let agent = call.by, call.verb == .write || call.verb == .read,
              let writer = scope.world.nodes[agent] else { return [] }
        let id = NodeID("\(event.provider.raw)/artifact/\(path)")
        if scope.world.nodes[id] != nil { return Router.run(Target.node(id, in: scope.world), event, &scope) }
        let before = scope.world.paths[path] ?? []
        let sessions = before.union([scope.world.root(of: agent)])
        scope.world.paths[path] = sessions
        guard call.verb == .write, Files.qualifies(path, (before: before.count, after: sessions.count), scope.text(Files.key)) else {
            return []
        }
        scope.world.paths[path] = nil
        var node = Node(id: id, kind: .artifact, provider: event.provider, owner: agent, project: writer.project,
                        name: Namer.lastComponent(path), state: "", since: event.at)
        node.facts.path = path
        scope.world.nodes[id] = node
        return Router.run(Target.node(id, in: scope.world), event, &scope)
    }

    /// The session takes the event. A permission also starts its request, classified once.
    /// The request takes the event that starts it too, so it can pass at once when Halo does not answer.
    static func blocked(_ blocker: Blocker, _ event: Event, _ scope: inout Scope) -> [Effect] {
        let effects = Router.run(Target.node(event.subject, in: scope.world), event, &scope)
        guard case .permission(let request) = blocker, let node = scope.world.nodes[event.subject] else { return effects }
        if scope.world.permissions[request.id] == nil {
            let rules = scope.text("permissions.riskRules")?.split(separator: "\n").map(String.init) ?? []
            let risk = Risk.classify(request.call, folder: node.project.raw, extra: rules)
            scope.world.permissions[request.id] = Permission(id: request.id, node: event.subject, call: request.call,
                                                             risk: risk, state: "", since: event.at, input: request.input)
        }
        return effects + Router.run(Target(chart: Charts.permission, slot: .permission(request.id), lazy: true), event, &scope)
    }

    /// A reading changes facts and flags, never state. The chart still sees it: a port makes a process listen.
    static func measured(_ reading: Reading, _ event: Event, _ scope: inout Scope) -> [Effect] {
        guard var node = scope.world.nodes[event.subject] else { return [] }
        Facts.apply(reading, to: &node)
        scope.world.nodes[event.subject] = node
        if reading.names { Names.rename(event.subject, &scope.world) }
        return Router.run(Target.node(event.subject, in: scope.world), event, &scope)
    }

    static func linked(_ event: Event, _ scope: inout Scope) -> [Effect] {
        guard case .linked(let to, let kind, let note) = event.kind, scope.world.nodes[event.subject] != nil,
              scope.world.nodes[to] != nil else { return [] }
        let edge = scope.world.count(Edge(from: event.subject, to: to, kind: kind, last: event.at))
        if let note { scope.world.edges[edge]?.note = note }
        return []
    }

    /// A message starts a new instance of chart 6 on the `talks` edge from the sender to its peer.
    static func sent(_ end: MessageEnd, _ event: Event, _ scope: inout Scope) -> [Effect] {
        guard let peer = end.peer, scope.world.nodes[event.subject] != nil, scope.world.nodes[peer] != nil else { return [] }
        let edge = scope.world.link(Edge(from: event.subject, to: peer, kind: .talks, last: event.at))
        scope.world.touch(edge, at: event.at)
        scope.world.edges[edge]?.hash = end.hash
        scope.world.edges[edge]?.note = end.summary
        scope.world.edges[edge]?.state = ""
        return Router.run(Target(chart: Charts.message, slot: .message(edge, hash: end.hash)), event, &scope)
    }

    static func window(_ window: UsageWindow, _ event: Event, _ scope: inout Scope) -> [Effect] {
        if !scope.world.usage.contains(where: { $0.name == window.name }) {
            scope.world.usage.append(UsageWindow(name: window.name, used: nil, resetsAt: nil, length: window.length))
        }
        return Router.run(Target(chart: Charts.usageWindow, slot: .usage(window.name), lazy: true), event, &scope)
    }
}

/// What a person asks for. The reducer stores every setting before a chart reads it.
enum Intents {
    static func route(_ intent: Intent, _ event: Event, _ scope: inout Scope) -> [Effect] {
        switch intent {
        case .decide(let id, _): return Router.run(Target(chart: Charts.permission, slot: .permission(id)), event, &scope)
        case .send: return send(event, &scope)
        case .start(let asked, let prompt, let name):
            guard let project = NewSessions.folder(asked, scope.world) else { return [] }
            return provider(of: project, scope.world).map { [.command($0, .start(project, prompt: prompt, name: name))] } ?? []
        case .resume(let node, let prompt): return command(node, .resume(node, prompt: prompt), scope.world)
        case .interrupt(let node): return command(node, .interrupt(node), scope.world)
        case .focusTerminal(let node): return scope.world.nodes[node]?.facts.terminal.map { [.focus($0)] } ?? []
        case .rename(let node, let name):
            scope.world.nodes[node]?.hints.chosen = name
            Names.rename(node, &scope.world)
            return []
        case .mute(let target, let on):
            if on { scope.world.muted.insert(target) } else { scope.world.muted.remove(target) }
            return []
        case .set(let setting): return set(setting, event, &scope)
        case .hide(let target, true): return Hide.start(target, event, &scope)
        case .hide(let target, false):
            scope.world.hidden[target] = nil
            return []
        case .end(let node): return Ends.command(node, scope.world)
        case .park: return Park.parkAll(event, &scope)
        case .resumeParked: return Router.run(Park.all(scope.world), event, &scope)
        }
    }

    static func command(_ node: NodeID, _ command: Command, _ world: World) -> [Effect] {
        world.nodes[node].map { [.command($0.provider, command)] } ?? []
    }

    /// The provider of a project's sessions, else the first provider Halo knows.
    static func provider(of project: ProjectID, _ world: World) -> ProviderID? {
        let agents = world.nodes.values.filter { $0.project == project && Names.isAgent($0.kind) }
        return agents.map(\.provider).min { $0.raw < $1.raw } ?? world.providers.keys.min { $0.raw < $1.raw }
    }

    /// A refused message with the same text is retried. Any other text starts a new instance of chart 11.
    static func send(_ event: Event, _ scope: inout Scope) -> [Effect] {
        guard let (node, text) = Chat.sent(event, in: scope.world), scope.world.nodes[node] != nil else { return [] }
        let hash = Chat.hash(text)
        let retry = scope.world.sends.values.filter { $0.node == node && $0.hash == hash && $0.state == "refused" }
            .min { $0.id.raw < $1.id.raw }
        let id = retry?.id ?? event.id
        if retry == nil {
            scope.world.sends[id] = ChatSend(id: id, node: node, hash: hash, state: "", since: event.at)
        }
        return Router.run(Target(chart: Charts.chatSend, slot: .send(id)), event, &scope)
    }

    static func set(_ setting: Setting, _ event: Event, _ scope: inout Scope) -> [Effect] {
        scope.world.settings[setting.key] = setting.value
        if setting.key == Own.key {
            let owners = scope.world.notices.keys.sorted { $0.raw < $1.raw }
            return Router.run(owners.map { Target(chart: Charts.notificationOwnership, slot: .notices($0)) }, event, &scope)
        }
        guard setting.key.hasPrefix("setup.") else { return [] }
        let step = String(setting.key.dropFirst("setup.".count))
        return Router.run(Target(chart: Charts.setupStep, slot: .setup(step), lazy: true), event, &scope)
    }
}

/// Where a new session starts. A start that names no folder takes the setting "sessions.folder",
/// and with no folder there the project of the newest session: the folder used last.
enum NewSessions {
    static let key = "sessions.folder"

    static func folder(_ asked: ProjectID, _ world: World) -> ProjectID? {
        guard asked.raw.isEmpty else { return asked }
        if case .text(let folder)? = world.settings[key], !folder.isEmpty { return ProjectID(folder) }
        let sessions = world.nodes.values.filter { $0.kind == .session && $0.owner == nil }
        return sessions.max { ($0.since, $0.id.raw) < ($1.since, $1.id.raw) }?.project
    }
}

/// Node names and kinds.
enum Names {
    static func isAgent(_ kind: NodeKind) -> Bool { kind == .session || kind == .subagent || kind == .teammate }

    /// An agent takes the Namer's name, unique in its project. A process takes its command.
    static func rename(_ id: NodeID, _ world: inout World) {
        guard let node = world.nodes[id] else { return }
        switch node.kind {
        case .session, .subagent, .teammate:
            let others = world.nodes.values.filter { $0.id != id && $0.project == node.project && isAgent($0.kind) }
            world.nodes[id]?.name = Namer.name(node.hints, taken: Set(others.map(\.name)))
        case .process:
            world.nodes[id]?.name = node.hints.chosen ?? node.hints.title ?? node.hints.prompt ?? node.name
        case .connection, .artifact:
            world.nodes[id]?.name = node.hints.chosen ?? node.name
        }
    }
}

extension NameHints {
    /// Later hints win, except the first prompt, which stays.
    mutating func merge(_ newer: NameHints) {
        chosen = newer.chosen ?? chosen
        agent = newer.agent ?? agent
        title = newer.title ?? title
        prompt = prompt ?? newer.prompt
        folder = newer.folder ?? folder
    }
}

extension Facts {
    /// Where each reading lands. The three names are hints: the Namer picks among them.
    static func apply(_ reading: Reading, to node: inout Node) {
        switch reading {
        case .name(let name): node.hints.chosen = name
        case .agentName(let name): node.hints.agent = name
        case .title(let title): node.hints.title = title
        case .pid(let pid): node.facts.pid = pid
        case .model(let model): node.facts.model = model
        case .folder(let folder): node.facts.folder = folder
        case .branch(let branch): node.facts.branch = branch
        case .review(let review): node.facts.review = review
        case .tokens(let tokens): node.facts.tokens = node.facts.tokens.map { $0.adding(tokens) } ?? tokens
        case .context(let context): node.facts.context = context
        case .cost(let cost): node.facts.cost = cost
            node.facts.costIsEstimate = false
        case .estimatedCost(let cost): node.facts.estimate(cost)
        case .tasks(let tasks): node.facts.tasks = tasks
        case .lines(let lines): node.facts.lines = lines
        case .ports(let ports): node.facts.ports = ports
        case .compacting(let on): if on { node.flags.insert(.compacting) } else { node.flags.remove(.compacting) }
        case .terminal(let terminal): node.facts.terminal = terminal
        case .transcript(let path): node.facts.transcript = path
        }
    }

    /// Decision 9.19: estimates add up while no real cost has arrived. After a real cost they are ignored.
    mutating func estimate(_ cost: Decimal) {
        guard self.cost == nil || costIsEstimate else { return }
        self.cost = (self.cost ?? 0) + cost
        costIsEstimate = true
    }
}

extension TokenCount {
    /// Two usages together. The node size reads lifetime tokens (decision 9.19).
    func adding(_ other: TokenCount) -> TokenCount {
        TokenCount(input: input + other.input, output: output + other.output,
                   cacheRead: cacheRead + other.cacheRead, cacheWrite: cacheWrite + other.cacheWrite)
    }
}

extension Reading {
    var names: Bool {
        switch self {
        case .name, .agentName, .title: true
        default: false
        }
    }
}

/// Which written files become artifacts. The setting "sessions.artifacts" is "documents" (the default), "all" or "none".
enum Files {
    static let key = "sessions.artifacts"
    static let documents: Set<String> = ["md", "mdx", "txt", "html", "pdf", "png", "jpg", "svg", "csv", "json", "ipynb"]

    /// A document the session created, or a file two or more sessions touched.
    /// `sessions` counts the sessions that touched the file before this write, and with it.
    static func qualifies(_ path: String, _ sessions: (before: Int, after: Int), _ mode: String?) -> Bool {
        switch mode {
        case "all": return true
        case "none": return false
        default:
            let name = path.split(separator: "/").last.map(String.init) ?? path
            let type = name.contains(".") ? name.split(separator: ".").last.map { $0.lowercased() } ?? "" : ""
            return (sessions.before == 0 && documents.contains(type)) || sessions.after >= 2
        }
    }
}
