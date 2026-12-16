import Foundation
import HaloKit

/// Words of a row before the names are known. The names fill in at the end of the pass,
/// so a row written before a session got its name shows the name the session ends with.
enum Piece: Sendable, Equatable {
    case text(String)
    case name(NodeID)
}

/// A row of the event list, before the names fill in.
struct RowNote: Sendable {
    let id: EventID
    let at: Date
    let kind: HistoryRow.Kind
    let lane: NodeID
    var title: [Piece] = []
    var detail: [Piece] = []

    init(_ event: Event, _ kind: HistoryRow.Kind, lane: NodeID) {
        id = event.id
        at = event.at
        self.kind = kind
        self.lane = lane
    }
}

/// One pass of the reducer over the events of a range, from the World at its start.
/// The charts decide every state: a lane segment starts where a session's published look changes.
/// Marks, arcs and rows read what the events say: a message, a wait, a failure, a written file.
struct TapeRecorder {
    static let ownerDepth = 4

    private(set) var world: World
    private let looks: any LookSource
    private let clock: HistoryClock
    private var open: [NodeID: LaneSegment] = [:]
    private(set) var segments: [NodeID: [LaneSegment]] = [:]
    private(set) var marks: [NodeID: [LaneMark]] = [:]
    private(set) var arcs: [LaneArc] = []
    private(set) var notes: [RowNote] = []
    private(set) var order: [NodeID] = []
    private(set) var names: [NodeID: String] = [:]
    private(set) var usage: UsageRecorder
    private var projects: [NodeID: ProjectID] = [:]
    private var owners: [NodeID: NodeID] = [:]
    private var calls: [ToolCallID: ToolCall] = [:]
    private let showsUnknown: Bool
    /// The sessions, subagents and teammates the pass knows. Only their events run through the reducer.
    private var agents: Set<NodeID> = []

    init(_ input: HistoryTape.Input) {
        world = input.start.agentsOnly
        looks = input.looks
        clock = HistoryClock(calendar: input.calendar)
        showsUnknown = input.showsUnknown
        usage = UsageRecorder(calendar: input.calendar, start: input.start, at: input.interval.start)
        for node in input.start.nodes.values.sorted(by: { $0.since < $1.since }) { see(node, at: input.interval.start) }
    }

    static func isLane(_ kind: NodeKind) -> Bool { kind == .session || kind == .teammate }
    static func isAgent(_ kind: NodeKind) -> Bool { isLane(kind) || kind == .subagent }

    var projectsByLane: [NodeID: ProjectID] { projects }

    // MARK: - One event

    /// An agent's event runs through the reducer. Any other event only adds its row, its mark or its reading,
    /// because no chart of an agent reads it, and the reducer runs faster on the agents alone.
    mutating func record(_ event: Event) {
        guard folds(event) else { return observe(event) }
        let before = world
        let (after, effects) = HaloKit.reduce(world, event)
        world = after
        for effect in effects {
            guard case .publish(let patch) = effect else { continue }
            follow(patch, at: event.at)
        }
        note(event)
        if case .toolStarted(let call) = event.kind { calls[call.id] = call }
        let lane = lane(of: event.subject)
        usage.record(event, before: before.nodes[event.subject], after: lane == event.subject ? after.nodes[event.subject] : nil)
    }

    private func folds(_ event: Event) -> Bool {
        if case .appeared(let seed) = event.kind { return Self.isAgent(seed.kind) }
        return agents.contains(event.subject)
    }

    private mutating func observe(_ event: Event) {
        if case .appeared(let seed) = event.kind, let owner = seed.owner { owners[event.subject] = owner }
        note(event)
        usage.record(event, before: nil, after: nil)
    }

    private mutating func follow(_ patch: WorldPatch, at time: Date) {
        for node in patch.nodes { see(node, at: time) }
        for id in patch.removedNodes { close(id, at: time) }
    }

    /// Notes a node's name and owner, and moves its lane to the look the charts publish.
    private mutating func see(_ node: Node, at time: Date) {
        names[node.id] = node.name
        if let owner = node.owner { owners[node.id] = owner }
        if Self.isAgent(node.kind) { agents.insert(node.id) }
        guard Self.isLane(node.kind) else { return }
        if projects[node.id] == nil { order.append(node.id) }
        projects[node.id] = node.project
        move(node.id, to: LaneSegment.look(looks.look(of: node)), at: time)
    }

    private mutating func move(_ id: NodeID, to look: LaneSegment.Look?, at time: Date) {
        guard open[id]?.look != look else { return }
        close(id, at: time)
        guard let look else { return }
        open[id] = LaneSegment(start: time, end: time, look: look)
    }

    private mutating func close(_ id: NodeID, at time: Date) {
        guard var segment = open.removeValue(forKey: id) else { return }
        segment.end = time
        if segment.end > segment.start { segments[id, default: []].append(segment) }
    }

    /// The segments still open run to the end of the range.
    func segments(endingAt end: Date) -> [NodeID: [LaneSegment]] {
        var all = segments
        for (id, var segment) in open where end > segment.start {
            segment.end = end
            all[id, default: []].append(segment)
        }
        return all
    }

    /// The session a node belongs to: itself, or the session that owns it.
    func lane(of id: NodeID) -> NodeID? {
        var current = id
        for _ in 0..<Self.ownerDepth {
            if projects[current] != nil { return current }
            guard let owner = owners[current] else { return nil }
            current = owner
        }
        return nil
    }

    // MARK: - Rows, marks and arcs

    private mutating func note(_ event: Event) {
        switch event.kind {
        case .messageSent(let message): noteMessage(event, message)
        case .messageRefused(let message): noteRefused(event, message)
        case .blocked(let blocker): noteBlocked(event, blocker)
        case .toolEnded(let id, .failed(let reason)): noteFailedCall(event, calls[id], reason)
        case .toolEnded(let id, .ok): noteWrite(event, calls[id])
        case .turnEnded(.failed(let reason)): noteFailedTurn(event, reason)
        case .exited(let status) where status != 0: noteExit(event, status)
        case .slept(let wake): noteRan(event, wake)
        case .appeared(let seed) where Self.isLane(seed.kind): noteStarted(event, seed)
        case .unknown(let name, let payload) where showsUnknown: noteUnknown(event, name, bytes: payload.count)
        default: break
        }
    }

    /// An event of a newer provider that no chart reads: its name, its provider and the size of its payload.
    private mutating func noteUnknown(_ event: Event, _ name: String, bytes: Int) {
        var row = RowNote(event, .unknown, lane: lane(of: event.subject) ?? event.subject)
        row.title = [.text("Unknown event · \(name)")]
        row.detail = [.text("\(event.provider.raw) · \(bytes) bytes")]
        notes.append(row)
    }

    private mutating func noteMessage(_ event: Event, _ message: MessageEnd) {
        guard let from = lane(of: event.subject) else { return }
        var row = RowNote(event, .message, lane: from)
        row.title = [.name(event.subject)] + (message.peer.map { [.text(" → "), .name($0)] } ?? [.text(" sent a message")])
        row.detail = [.text("\u{201C}\(message.summary)\u{201D}")]
        notes.append(row)
        guard let peer = message.peer.flatMap(lane(of:)), peer != from else { return }
        arcs.append(LaneArc(at: event.at, from: from, to: peer, hash: message.hash, refused: false))
    }

    private mutating func noteRefused(_ event: Event, _ message: MessageEnd) {
        guard let from = lane(of: event.subject) else { return }
        var row = RowNote(event, .refused, lane: from)
        row.title = [.text("Message not delivered")]
        row.detail = [.name(event.subject)] + (message.peer.map { [.text(" → "), .name($0)] } ?? []) + [.text(" · \(message.summary)")]
        notes.append(row)
        if let index = arcs.lastIndex(where: { $0.hash == message.hash && $0.from == from }) { arcs[index].refused = true }
    }

    private mutating func noteBlocked(_ event: Event, _ blocker: Blocker) {
        guard let lane = lane(of: event.subject) else { return }
        var row = RowNote(event, .needsYou, lane: lane)
        row.title = [.name(event.subject), .text(" needs you")]
        row.detail = [.text(Self.words(of: blocker))]
        notes.append(row)
    }

    static func words(of blocker: Blocker) -> String {
        switch blocker {
        case .permission(let request): "\(request.call.tool) · \(request.call.summary)"
        case .question(let call): "Question · \(call.summary)"
        case .plan(let call): "Plan · \(call.summary)"
        }
    }

    private mutating func noteFailedCall(_ event: Event, _ call: ToolCall?, _ reason: String) {
        guard let lane = lane(of: event.subject) else { return }
        var row = RowNote(event, .failure, lane: lane)
        row.title = [.text(call.map { "\($0.tool) · \(reason)" } ?? reason)]
        row.detail = [.name(event.subject)] + (call.map { [.text(" · \($0.summary)")] } ?? [])
        notes.append(row)
        marks[lane, default: []].append(LaneMark(at: event.at, kind: .error))
    }

    private mutating func noteFailedTurn(_ event: Event, _ reason: String) {
        guard let lane = lane(of: event.subject) else { return }
        var row = RowNote(event, .failure, lane: lane)
        row.title = [.name(event.subject), .text(" stopped")]
        row.detail = [.text(reason)]
        notes.append(row)
        marks[lane, default: []].append(LaneMark(at: event.at, kind: .error))
    }

    private mutating func noteExit(_ event: Event, _ status: Int32) {
        guard let lane = lane(of: event.subject) else { return }
        var row = RowNote(event, .failure, lane: lane)
        row.title = [.name(event.subject), .text(" exited with \(status)")]
        row.detail = [.name(lane)]
        notes.append(row)
        marks[lane, default: []].append(LaneMark(at: event.at, kind: .error))
    }

    /// A write that ended well, to a file the charts keep as an artifact.
    private mutating func noteWrite(_ event: Event, _ call: ToolCall?) {
        guard let call, call.verb == .write, let lane = lane(of: call.by ?? event.subject) else { return }
        let files = world.nodes.values.filter { $0.kind == .artifact && call.paths.contains($0.facts.path ?? "") }
        for file in files {
            var row = RowNote(event, .file, lane: lane)
            row.title = [.text("\(file.name) written")]
            row.detail = [.name(call.by ?? event.subject)] + (call.lines.map { [.text(" · +\($0.added) −\($0.removed)")] } ?? [])
            notes.append(row)
            marks[lane, default: []].append(LaneMark(at: event.at, kind: .file))
        }
    }

    private mutating func noteRan(_ event: Event, _ wake: Wake) {
        guard let lane = lane(of: event.subject) else { return }
        var row = RowNote(event, .ran, lane: lane)
        row.title = [.name(event.subject), .text(" ran")]
        let every = wake.every.map { " · every \(Int($0 / 60)) min" } ?? ""
        row.detail = [.text("next run \(clock.time(wake.at))" + every)]
        notes.append(row)
    }

    private mutating func noteStarted(_ event: Event, _ seed: NodeSeed) {
        var row = RowNote(event, .started, lane: event.subject)
        row.title = [.name(event.subject), .text(" started")]
        row.detail = [.text(URL(filePath: seed.project.raw).lastPathComponent)]
        notes.append(row)
    }
}

/// The 5-hour window, and tokens and cost per hour of each session, read from the range's events.
struct UsageRecorder {
    static let window = "session"
    /// The length of that window, for the reset times the strip lists.
    static let length: TimeInterval = 5 * 3_600

    private let calendar: Calendar
    private(set) var track = UsageTrack()
    private var resetsAt: Date?
    private var hours: [Date: Int] = [:]

    init(calendar: Calendar, start: World, at moment: Date) {
        self.calendar = calendar
        if let window = start.usage.first(where: { $0.name == Self.window }) { read(window, at: moment) }
    }

    /// `after` is the subject when it is a session, so its readings count in its lane.
    mutating func record(_ event: Event, before: Node?, after: Node?) {
        if case .usageWindow(let window) = event.kind, window.name == Self.window { read(window, at: event.at) }
        guard case .measured = event.kind, let after else { return }
        spend(before?.facts, after, at: event.at)
    }

    /// A reading after the last reset time draws the drop to zero first.
    private mutating func read(_ window: UsageWindow, at time: Date) {
        guard let used = window.used else { return }
        if let reset = resetsAt, reset <= time, let last = track.window.last {
            track.window.append(UsageTrack.Point(at: reset, used: last.used))
            track.window.append(UsageTrack.Point(at: reset, used: 0))
        }
        track.window.append(UsageTrack.Point(at: time, used: min(max(used, 0), 1)))
        if let next = window.resetsAt, !track.resets.contains(next) { track.resets.append(next) }
        resetsAt = window.resetsAt
    }

    /// What one reading added to the session's tokens and cost. A real cost that replaces a larger estimate adds nothing.
    private mutating func spend(_ before: Facts?, _ after: Node, at time: Date) {
        let tokens = Self.added(before?.tokens, after.facts.tokens)
        let cost = max(0, (after.facts.cost ?? 0) - (before?.cost ?? 0))
        guard tokens != nil || cost > 0 else { return }
        let index = hour(of: time)
        if let tokens { track.hours[index].tokens[after.id, default: TokenCount(input: 0, output: 0)].add(tokens) }
        if cost > 0 { track.hours[index].cost[after.id, default: 0] += cost }
    }

    private mutating func hour(of time: Date) -> Int {
        let start = calendar.dateInterval(of: .hour, for: time)?.start ?? time
        if let index = hours[start] { return index }
        track.hours.append(UsageTrack.Hour(start: start))
        hours[start] = track.hours.count - 1
        return track.hours.count - 1
    }

    static func added(_ before: TokenCount?, _ after: TokenCount?) -> TokenCount? {
        guard let after, after != before else { return nil }
        let base = before ?? TokenCount(input: 0, output: 0)
        return TokenCount(
            input: max(0, after.input - base.input), output: max(0, after.output - base.output),
            cacheRead: max(0, after.cacheRead - base.cacheRead), cacheWrite: max(0, after.cacheWrite - base.cacheWrite)
        )
    }
}

extension TokenCount {
    mutating func add(_ other: TokenCount) {
        input += other.input
        output += other.output
        cacheRead += other.cacheRead
        cacheWrite += other.cacheWrite
    }

    /// Input and output, with the cache when asked. Cache tokens are off by default, because they dwarf the rest.
    func total(cache: Bool) -> Int {
        input + output + (cache ? cacheRead + cacheWrite : 0)
    }
}

extension World {
    /// The agents and the lines between them: what the charts of agents read.
    var agentsOnly: World {
        var copy = self
        copy.nodes = nodes.filter { TapeRecorder.isAgent($0.value.kind) }
        copy.edges = edges.filter { copy.nodes[$0.value.from] != nil && copy.nodes[$0.value.to] != nil }
        return copy
    }
}
