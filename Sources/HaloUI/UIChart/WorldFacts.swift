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

    public init(_ world: World, looks: some LookSource, recent: TimeInterval = 24 * 3600) {
        let shown = Self.shown(world)
        let sessions = shown.filter { $0.kind == .session || $0.kind == .teammate }
        let sessionLooks = sessions.map { ($0, looks.look(of: $0)) }
        link = Self.link(world.providers.values)
        isLive = world.core == "live"
        working = sessionLooks.filter { Self.working.contains($0.1) }.count
        idle = sessionLooks.filter { Self.resting.contains($0.1) }.count
        needsYou = sessionLooks.filter { $0.1 == .needsYou }.count
        waiting = shown.filter { looks.look(of: $0) == .needsYou }.count
        let live = sessionLooks.filter { Self.live.contains($0.1) }.map(\.0)
        liveSessions = live.sorted { Self.before($0, $1, looks) }.map(\.id)
        hasRecentSession = !live.isEmpty || sessionLooks.contains { $0.1 == .dormant && world.at.timeIntervalSince($0.0.since) < recent }
    }

    /// The nodes that count. A hidden node, and a node of a hidden session or project, counts on no surface (chart 14).
    static func shown(_ world: World) -> [Node] {
        world.hidden.isEmpty ? Array(world.nodes.values) : world.nodes.values.filter { !world.isHidden($0.id) }
    }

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

    static func before(_ first: Node, _ second: Node, _ looks: some LookSource) -> Bool {
        let ranks = (FocusMap.rank(first, looks.look(of: first)), FocusMap.rank(second, looks.look(of: second)))
        if ranks.0 != ranks.1 { return ranks.0 < ranks.1 }
        return first.since < second.since
    }
}
