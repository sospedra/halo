import Foundation
import HaloKit

/// The runtime path from a process sighting to the events of chart 3 (§ Process ownership).
///
/// 1. A new process takes its owner from the providers' `owner(of:)`, else from its parent.
/// 2. A process whose PID is its session's own is that agent. It gets no node, and its children do.
/// 3. A node stands for one job: a child of an agent, or an orphan that launchd adopted, such as a daemonized
///    server. Its descendants of the same owner fold into it and add their ports to it.
///    When a process exits, launchd adopts its children, so a folded child becomes a node of its own.
/// 4. A process waits while its owner is not in the World, and while its parent is outside the tracked tree
///    until its session's PID says it is the agent itself.
/// 5. The tracker shows a process only once it has lived 2 s, or when it listens. So a hook, a status line run
///    or a build step that ends sooner reaches no step of this path: no event, no reduce and no patch.
///
/// Every event comes from provider "system", about a node "system/process/<pid>".
public struct ProcessFeed: Sendable {
    public static let provider = ProviderID("system")

    enum Input: Sendable {
        case sighting(ProcessSighting)
        case changed                        // the World changed, so a waiting process may go on
    }

    let runtime: Runtime
    let tracker: any ProcessTracker
    let alive: @Sendable (Int32) -> Bool

    public init(runtime: Runtime, tracker: any ProcessTracker, alive: @escaping @Sendable (Int32) -> Bool = ProcessFeed.isAlive) {
        self.runtime = runtime
        self.tracker = tracker
        self.alive = alive
    }

    public static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Runs until the tracker stops or the task that runs it is cancelled. One loop takes every input in order,
    /// and the runtime reduces each event before the loop takes the next input.
    public func run() async {
        await sweep()
        let (inputs, door) = AsyncStream.makeStream(of: Input.self)
        let sightings = tracker.sightings()
        let patches = runtime.patches()
        let readers = [
            Task {
                for await sighting in sightings { door.yield(.sighting(sighting)) }
                door.finish()
            },
            Task {
                for await _ in patches { door.yield(.changed) }
            },
        ]
        defer { readers.forEach { $0.cancel() } }
        var book = ProcessBook()
        for await input in inputs {
            await step(input, &book)
        }
    }

    /// After a relaunch the World still holds the processes of the last run. Each live one whose PID is gone
    /// gets vanished, and chart 3 takes it to gone. The tracker reports the ones still running as new.
    func sweep() async {
        let world = await runtime.world
        let looks = ChartLooks()
        let live: Set<NodeLook> = [.running, .listening]
        let gone = world.nodes.values.filter { node in
            node.kind == .process && live.contains(looks.look(of: node)) && !(node.facts.pid.map(alive) ?? false)
        }
        for node in gone.sorted(by: { $0.id.raw < $1.id.raw }) {
            await runtime.feed(event(ProcessNote(subject: node.id, kind: .vanished)))
        }
    }

    private func step(_ input: Input, _ book: inout ProcessBook) async {
        let notes: [ProcessNote]
        switch input {
        case .sighting(let sighting):
            notes = book.take(sighting, owner: owner(of: sighting), in: await runtime.world)
        case .changed:
            guard book.isWaiting else { return }
            notes = book.settle(in: await runtime.world)
        }
        for note in notes { await runtime.feed(event(note)) }
    }

    /// Only a new process asks the providers. The book knows the owner of a process it holds.
    private func owner(of sighting: ProcessSighting) -> NodeID? {
        guard sighting.change == .new else { return nil }
        return runtime.parts.providers.owner(of: sighting)
    }

    private func event(_ note: ProcessNote) -> Event {
        let id = EventID("\(Self.provider.raw)/\(note.kind.name)/\(runtime.parts.newID())")
        return Event(id: id, at: runtime.parts.scheduler.now(), provider: Self.provider, subject: note.subject, kind: note.kind)
    }
}

/// One event the book asks the runtime to reduce.
struct ProcessNote: Equatable, Sendable {
    let subject: NodeID
    let kind: EventKind
}

/// The processes of the providers' agents, and the node each one counts toward. A pure value: the World comes in.
struct ProcessBook {
    enum Role: Equatable {
        case waiting
        case agent
        case node(NodeID)
        case folded
    }

    enum Decision {
        case agent, node, folded
    }

    struct Entry {
        var sighting: ProcessSighting
        var owner: NodeID
        var role = Role.waiting
        var ports: [UInt16] = []
    }

    private(set) var entries: [Int32: Entry] = [:]
    private var published: [NodeID: [UInt16]] = [:]

    var isWaiting: Bool { entries.values.contains { $0.role == .waiting } }

    mutating func take(_ sighting: ProcessSighting, owner: NodeID?, in world: World) -> [ProcessNote] {
        switch sighting.change {
        case .new: appeared(sighting, owner: owner, in: world)
        case .ports(let ports): measured(sighting.pid, ports)
        case .exited(let status): exited(sighting.pid, status: status, in: world)
        }
    }

    /// Decides every waiting process whose owner and parent are known now, parents first.
    mutating func settle(in world: World) -> [ProcessNote] {
        var notes: [ProcessNote] = []
        for pid in waitingParentsFirst() {
            guard let entry = entries[pid], let decision = decision(for: entry, in: world) else { continue }
            notes += assign(decision, to: pid, in: world)
        }
        return notes
    }

    // MARK: - Changes

    /// A new PID. A PID the book holds is the same process after an exec: it keeps its node, under its new name.
    private mutating func appeared(_ sighting: ProcessSighting, owner: NodeID?, in world: World) -> [ProcessNote] {
        if let known = entries[sighting.pid] {
            entries[sighting.pid]?.sighting = sighting
            return Self.renamed(known, to: sighting)
        }
        guard let owner = owner ?? sighting.parent.flatMap({ entries[$0]?.owner }) else { return [] }
        entries[sighting.pid] = Entry(sighting: sighting, owner: owner)
        return settle(in: world)
    }

    /// The node's name follows an exec, as a later name hint.
    static func renamed(_ entry: Entry, to sighting: ProcessSighting) -> [ProcessNote] {
        let name = ProcessName.of(sighting)
        guard case .node(let id) = entry.role, name != ProcessName.of(entry.sighting) else { return [] }
        return [ProcessNote(subject: id, kind: .measured(.title(name)))]
    }

    private mutating func measured(_ pid: Int32, _ ports: [UInt16]) -> [ProcessNote] {
        guard entries[pid] != nil else { return [] }
        entries[pid]?.ports = ports
        guard let holder = target(of: pid) else { return [] }
        return publishPorts(of: holder)
    }

    /// A node exits with its status. A folded process takes its ports off its node.
    /// launchd adopts the children of the process, so its folded children become nodes of their own.
    /// The tracker also reports the exit of a parent it never showed, for a child that outlived it:
    /// the book holds no entry for that parent, and the child moves to launchd all the same.
    private mutating func exited(_ pid: Int32, status: Int32, in world: World) -> [ProcessNote] {
        let holder = target(of: pid)
        let children = entries.filter { $0.value.sighting.parent == pid }.keys.sorted()
        for child in children { entries[child]?.sighting.parent = 1 }
        guard let entry = entries.removeValue(forKey: pid) else { return settle(in: world) }
        var notes = children.filter { entries[$0]?.role == .folded }.flatMap { makeNode($0, in: world) }
        if case .node(let id) = entry.role {
            published[id] = nil
            notes.append(ProcessNote(subject: id, kind: .exited(status: status)))
        } else if let holder {
            notes += publishPorts(of: holder)
        }
        return notes + settle(in: world)
    }

    // MARK: - Decisions

    /// A process folds only into a parent of the same owner. A parent of another owner, or outside the tracked tree,
    /// leaves it waiting: it is an agent whose session's PID has not arrived yet, such as a claude started by a Bash call.
    private func decision(for entry: Entry, in world: World) -> Decision? {
        guard world.nodes[entry.owner] != nil else { return nil }
        if Self.sessionPID(above: entry.owner, in: world) == entry.sighting.pid { return .agent }
        let parent = entry.sighting.parent ?? 0
        if let above = entries[parent], above.owner == entry.owner || above.role == .agent {
            return Self.decision(under: above.role)
        }
        return parent <= 1 ? .node : nil
    }

    static func decision(under role: Role) -> Decision? {
        switch role {
        case .waiting: nil
        case .agent: .node
        case .node, .folded: .folded
        }
    }

    private mutating func assign(_ decision: Decision, to pid: Int32, in world: World) -> [ProcessNote] {
        switch decision {
        case .agent:
            entries[pid]?.role = .agent
            return []
        case .folded:
            entries[pid]?.role = .folded
            guard let holder = target(of: pid) else { return [] }
            return publishPorts(of: holder)
        case .node:
            return makeNode(pid, in: world)
        }
    }

    // MARK: - Nodes

    private mutating func makeNode(_ pid: Int32, in world: World) -> [ProcessNote] {
        guard let entry = entries[pid], let owner = world.nodes[entry.owner] else { return [] }
        let (id, seen) = nodeID(for: entry, in: world)
        entries[pid]?.role = .node(id)
        published[id] = seen ? world.nodes[id]?.facts.ports ?? [] : []
        let birth = seen ? [] : Self.birth(of: entry, as: id, in: owner.project)
        guard !seen || !ports(of: id).isEmpty else { return birth }
        return birth + publishPorts(of: id)
    }

    static func birth(of entry: Entry, as id: NodeID, in project: ProjectID) -> [ProcessNote] {
        let hints = NameHints(prompt: ProcessName.of(entry.sighting))
        let seed = NodeSeed(kind: .process, project: project, owner: entry.owner, hints: hints)
        let folder = entry.sighting.folder.map { [ProcessNote(subject: id, kind: .measured(.folder($0)))] } ?? []
        return [
            ProcessNote(subject: id, kind: .appeared(seed)),
            ProcessNote(subject: id, kind: .measured(.pid(entry.sighting.pid))),
        ] + folder
    }

    /// "system/process/<pid>". A live node of the same PID and owner is this process, seen again after a relaunch.
    /// It keeps its ports until the tracker reports some, so a relaunch does not flicker them.
    /// When an earlier process used the PID, the node takes the next free suffix, such as "system/process/<pid>-2".
    private func nodeID(for entry: Entry, in world: World) -> (id: NodeID, seen: Bool) {
        let base = NodeID("\(ProcessFeed.provider.raw)/process/\(entry.sighting.pid)")
        if let node = world.nodes[base], Self.isRunning(node, as: entry), !holds(base) { return (base, true) }
        let free = sequence(first: 1) { $0 + 1 }.lazy
            .map { $0 == 1 ? base : NodeID("\(base.raw)-\($0)") }
            .first { world.nodes[$0] == nil && !holds($0) }
        return (free ?? base, false)
    }

    private func holds(_ id: NodeID) -> Bool {
        entries.values.contains { $0.role == .node(id) }
    }

    static func isRunning(_ node: Node, as entry: Entry) -> Bool {
        let look = ChartLooks().look(of: node)
        let live = look == .running || look == .listening
        return live && node.owner == entry.owner && node.facts.pid == entry.sighting.pid
    }

    // MARK: - Ports

    /// The node a process counts toward: its own, or the nearest node above it.
    func target(of pid: Int32) -> NodeID? {
        var current = entries[pid]
        for _ in 0...entries.count {
            switch current?.role {
            case .node(let id): return id
            case .folded: current = current?.sighting.parent.flatMap { entries[$0] }
            default: return nil
            }
        }
        return nil
    }

    /// The ports of a node and of every process folded into it.
    func ports(of id: NodeID) -> [UInt16] {
        let members = entries.filter { target(of: $0.key) == id }.values
        return Array(Set(members.flatMap(\.ports))).sorted()
    }

    /// The node's ports, when they changed since the last reading.
    private mutating func publishPorts(of id: NodeID) -> [ProcessNote] {
        let ports = ports(of: id)
        guard ports != published[id] ?? [] else { return [] }
        published[id] = ports
        return [ProcessNote(subject: id, kind: .measured(.ports(ports)))]
    }

    // MARK: - Lineage

    private func waitingParentsFirst() -> [Int32] {
        let waiting = entries.filter { $0.value.role == .waiting }.keys
        let depths = Dictionary(uniqueKeysWithValues: waiting.map { ($0, depth(of: $0)) })
        return waiting.sorted { (depths[$0] ?? 0, $0) < (depths[$1] ?? 0, $1) }
    }

    /// How many ancestors of a process the book holds.
    private func depth(of pid: Int32) -> Int {
        var depth = 0
        var parent = entries[pid]?.sighting.parent
        while let above = parent.flatMap({ entries[$0] }), depth < entries.count {
            depth += 1
            parent = above.sighting.parent
        }
        return depth
    }

    // MARK: - Agents

    /// The PID of the session above an agent: the agent itself, or the owner at the top of its chain.
    static func sessionPID(above agent: NodeID, in world: World) -> Int32? {
        var current = agent
        var seen: Set<NodeID> = [agent]
        while let owner = world.nodes[current]?.owner, seen.insert(owner).inserted { current = owner }
        return world.nodes[current]?.facts.pid
    }
}

/// The name of a process node: the command a person would type, in three words at most, such as "next dev".
enum ProcessName {
    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]
    static let interpreters: Set<String> = ["node", "python", "python3", "ruby", "perl", "bun", "deno", "php"]
    static let wrappers: Set<String> = ["nohup", "exec", "time", "env", "command"]
    static let builtins: Set<String> = ["cd", "exit", "export", "source", ".", "pwd", "true", "false", "set", "setopt", "unset", "wait"]
    static let maxWords = 3

    static func of(_ sighting: ProcessSighting) -> String {
        let words = words(sighting.arguments)
        return words.isEmpty ? sighting.command : words.joined(separator: " ")
    }

    /// A shell names the command of its script. An interpreter names its script. Any other program names itself.
    static func words(_ arguments: [String]) -> [String] {
        guard let first = arguments.first else { return [] }
        let program = lastComponent(first)
        let rest = arguments.dropFirst()
        if shells.contains(program) { return script(in: rest).map(words(ofScript:)) ?? [program] }
        if interpreters.contains(program), let target = rest.first, target.contains("/") {
            return named(scriptName(target), rest.dropFirst())
        }
        return named(program, rest)
    }

    /// The program, then its leading plain words: no flag, no path, no number, no redirect.
    static func named(_ program: String, _ rest: ArraySlice<String>) -> [String] {
        let plain = rest.prefix { word in word.first?.isLetter == true && !word.contains("/") && !word.contains("=") }
        return Array(([program] + plain).prefix(maxWords))
    }

    /// The script of `sh -c`, the first word after the flag.
    static func script(in rest: ArraySlice<String>) -> String? {
        guard let flag = rest.firstIndex(where: { $0.hasPrefix("-") && $0.contains("c") }) else { return nil }
        return rest[(flag + 1)...].first { !$0.hasPrefix("-") }
    }

    /// The command a script evaluates, else its last command that is not a shell builtin.
    static func words(ofScript script: String) -> [String] {
        let command = evaluated(script) ?? mainCommand(script)
        let parts = command.split(whereSeparator: \.isWhitespace).map(String.init)
            .drop { wrappers.contains($0) || $0.contains("=") }
        guard let program = parts.first else { return [] }
        return named(lastComponent(program), parts.dropFirst())
    }

    /// The command inside `eval '…'`.
    static func evaluated(_ script: String) -> String? {
        guard let start = script.range(of: "eval '") else { return nil }
        let body = script[start.upperBound...]
        return body.firstIndex(of: "'").map { String(body[..<$0]) }
    }

    /// In "cd web && npm run dev | tee log", the command is "npm run dev".
    static func mainCommand(_ script: String) -> String {
        let commands = script.components(separatedBy: "&&").flatMap { $0.components(separatedBy: ";") }
            .map { ($0.components(separatedBy: "|").first ?? $0).trimmingCharacters(in: .whitespaces) }
        let program = { (command: String) in command.split(separator: " ").first.map(String.init) ?? "" }
        return commands.last { !$0.isEmpty && !builtins.contains(program($0)) } ?? script
    }

    static func scriptName(_ path: String) -> String {
        let name = lastComponent(path)
        return name.split(separator: ".").first.map(String.init) ?? name
    }

    static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}
