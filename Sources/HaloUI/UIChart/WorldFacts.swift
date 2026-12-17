import Foundation
import HaloKit

/// What the shell shows about the World: the provider link (chart 9), whether Core is live (chart 10),
/// the session counts of the status capsule, and the nodes that need you. The window never reads a StatePath.
/// Hidden nodes count for none of them.
public struct WorldFacts: Sendable, Equatable {
    public enum Link: Sendable, Equatable { case unknown, absent, hookless, hooked }

    public var link: Link
    public var isLive: Bool
    public var working: Int
    public var idle: Int
    public var needsYou: Int
    /// Every node that needs you, of any kind: the Dock badge and the menu bar count.
    public var waiting: Int
    /// Live sessions by priority, for the menu bar.
    public var liveSessions: [NodeID]
    /// A live session, or one that stopped within `recent`.
    public var hasRecentSession: Bool

    static let working: Set<NodeLook> = [.thinking, .tool]
    /// A sleeping session waits for its next run, so the status capsule counts it as idle, as the Graph board does.
    static let resting: Set<NodeLook> = [.idle, .sleeping]
    static let live: Set<NodeLook> = [.thinking, .tool, .needsYou, .idle, .sleeping]

    /// The nodes that count. A hidden node, and a node of a hidden session or project, counts on no surface (chart 14).
    static func shown(_ world: World) -> [Node] {
        world.hidden.isEmpty ? Array(world.nodes.values) : world.nodes.values.filter { !world.isHidden($0.id) }
    }

    public init(_ world: World, looks: some LookSource, recent: TimeInterval = 24 * 3600) {
        let shown = Self.shown(world)
        let sessions = shown.filter { $0.kind == .session || $0.kind == .teammate }
        let sessionLooks = sessions.map { ($0, looks.look(of: $0)) }
        link = Self.link(world.providers.values)
        isLive = Self.isLive(world)
        working = sessionLooks.filter { Self.working.contains($0.1) }.count
        idle = sessionLooks.filter { Self.resting.contains($0.1) }.count
        needsYou = sessionLooks.filter { $0.1 == .needsYou }.count
        waiting = shown.filter { looks.look(of: $0) == .needsYou }.count
        let live = sessionLooks.filter { Self.live.contains($0.1) }.map(\.0)
        liveSessions = live.sorted { Self.before($0, $1, looks) }.map(\.id)
        hasRecentSession = !live.isEmpty || sessionLooks.contains { $0.1 == .dormant && world.at.timeIntervalSince($0.0.since) < recent }
    }

    /// Chart 10 is live.
    static func isLive(_ world: World) -> Bool { world.core == "live" }

    /// Chart 8: an agent posts its own notices, so Halo posts none for it. Settings shows the callout.
    public static func agentOwnsNotices(_ world: World) -> Bool {
        world.notices.values.contains("agentOwns")
    }

    /// Hookless wins, so the banner shows while any provider is read-only. Absent only when every provider is absent.
    static func link(_ states: Dictionary<ProviderID, StatePath>.Values) -> Link {
        if states.isEmpty { return .unknown }
        if states.contains("hookless") { return .hookless }
        if states.allSatisfy({ $0 == "absent" }) { return .absent }
        return .hooked
    }

    /// By priority, then longest in its state. Two sessions that tie keep the order of their ids.
    static func before(_ first: Node, _ second: Node, _ looks: some LookSource) -> Bool {
        let ranks = (FocusMap.rank(first, looks.look(of: first)), FocusMap.rank(second, looks.look(of: second)))
        if ranks.0 != ranks.1 { return ranks.0 < ranks.1 }
        if first.since != second.since { return first.since < second.since }
        return first.id.raw < second.id.raw
    }
}

/// The facts of a World, kept in step with its patches. A patch moves only the nodes it names, so the facts
/// cost the same in a World of ten nodes and of ten thousand. `WorldFacts.init` reads a whole World once.
/// A hidden node has no entry. A change of the hidden set is rare, so the ledger reads the whole World again.
public struct FactsLedger: Sendable {
    /// What one node counts for: its look, and its place among the live sessions.
    struct Entry: Equatable {
        var isSession: Bool
        var look: NodeLook
        var rank: Int
        var since: Date

        init(_ node: Node, _ looks: some LookSource) {
            isSession = node.kind == .session || node.kind == .teammate
            look = looks.look(of: node)
            rank = FocusMap.rank(node, look)
            since = node.since
        }

        var isLive: Bool { isSession && WorldFacts.live.contains(look) }
        var isDormant: Bool { isSession && look == .dormant }
        /// A node counts when it is a session or a teammate, or when it needs you.
        var counts: Bool { isSession || look == .needsYou }
    }

    public private(set) var facts: WorldFacts
    private var entries: [NodeID: Entry] = [:]
    private var live: [NodeID: Entry] = [:]
    private var dormant: [NodeID: Date] = [:]
    private var newestDormant: Date?
    private let recent: TimeInterval

    /// The lists a moved node belongs to. Each is put in order again only when one of its nodes moved.
    struct Moved: OptionSet {
        let rawValue: Int
        static let live = Moved(rawValue: 1 << 0)
        static let dormant = Moved(rawValue: 1 << 1)
    }

    public init(_ world: World, looks: some LookSource, recent: TimeInterval = 24 * 3600) {
        self.recent = recent
        facts = WorldFacts(World(at: world.at), looks: looks, recent: recent)
        for node in WorldFacts.shown(world) { _ = move(node.id, to: Entry(node, looks)) }
        order([.live, .dormant])
        settle(world)
    }

    /// Takes one patch. `world` is the World after it.
    public mutating func apply(_ patch: WorldPatch, to world: World, looks: some LookSource) {
        if patch.hidden != nil {
            self = FactsLedger(world, looks: looks, recent: recent)
            return
        }
        var moved: Moved = []
        let hides = !world.hidden.isEmpty
        for node in patch.nodes {
            moved.formUnion(move(node.id, to: hides && world.isHidden(node.id) ? nil : Entry(node, looks)))
        }
        for id in patch.removedNodes { moved.formUnion(move(id, to: nil)) }
        order(moved)
        settle(world)
    }

    private mutating func order(_ moved: Moved) {
        if moved.contains(.live) { facts.liveSessions = Self.order(live) }
        if moved.contains(.dormant) { newestDormant = dormant.values.max() }
    }

    /// The facts that read the small tables of the World and its time.
    private mutating func settle(_ world: World) {
        facts.link = WorldFacts.link(world.providers.values)
        facts.isLive = WorldFacts.isLive(world)
        let rested = newestDormant.map { world.at.timeIntervalSince($0) < recent } ?? false
        facts.hasRecentSession = !live.isEmpty || rested
    }

    private mutating func move(_ id: NodeID, to next: Entry?) -> Moved {
        let new = next.flatMap { $0.counts ? $0 : nil }
        let old = entries[id]
        guard old != new else { return [] }
        entries[id] = new
        if let old { count(old, by: -1) }
        if let new { count(new, by: 1) }
        live[id] = new.flatMap { $0.isLive ? $0 : nil }
        dormant[id] = new.flatMap { $0.isDormant ? $0.since : nil }
        return Self.lists(old).union(Self.lists(new))
    }

    static func lists(_ entry: Entry?) -> Moved {
        guard let entry else { return [] }
        let live: Moved = entry.isLive ? .live : []
        return entry.isDormant ? live.union(.dormant) : live
    }

    private mutating func count(_ entry: Entry, by step: Int) {
        if entry.look == .needsYou { facts.waiting += step }
        guard entry.isSession else { return }
        if WorldFacts.working.contains(entry.look) { facts.working += step }
        if WorldFacts.resting.contains(entry.look) { facts.idle += step }
        if entry.look == .needsYou { facts.needsYou += step }
    }

    /// Live sessions by priority, then longest in state, then by id: the order of `WorldFacts.before`.
    static func order(_ live: [NodeID: Entry]) -> [NodeID] {
        live.sorted { first, second in
            if first.value.rank != second.value.rank { return first.value.rank < second.value.rank }
            if first.value.since != second.value.since { return first.value.since < second.value.since }
            return first.key.raw < second.key.raw
        }.map(\.key)
    }
}
