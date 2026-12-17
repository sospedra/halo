import Foundation

/// Which notify effects the reducer keeps. Halo posts a notice only while Core is live, only for a provider
/// whose notifications Halo owns (chart 8), only when the switch of its kind is on, and never for a muted or
/// hidden node or project.
enum Notices {
    /// The switches of the Notifications table: "notifications.<kind>". Process failed is off by default.
    static func isOn(_ kind: NoticeKind, in world: World) -> Bool {
        guard case .bool(let on) = world.settings["notifications.\(kind.rawValue)"] else { return kind != .processFailed }
        return on
    }

    static func keep(_ effects: [Effect], _ event: Event, in world: World) -> [Effect] {
        effects.filter { effect in
            guard case .notify(let notice) = effect else { return true }
            return allowed(notice, event, in: world)
        }
    }

    static func allowed(_ notice: Notice, _ event: Event, in world: World) -> Bool {
        guard Core.isLive(world), isOn(notice.kind, in: world) else { return false }
        let root = notice.node.map { world.root(of: $0) }
        let provider = root.flatMap { world.nodes[$0]?.provider } ?? event.provider
        guard owns(provider, in: world) else { return false }
        return !isMuted(notice.node, root, in: world) && !(notice.node.map(world.isHidden) ?? false)
    }

    /// Halo's own notices, such as the daily summary, need Halo to own the notices of one provider at least.
    static func owns(_ provider: ProviderID, in world: World) -> Bool {
        guard provider == ProviderID("halo") else { return world.notices[provider] == "haloOwns" }
        return world.notices.values.contains("haloOwns")
    }

    static func isMuted(_ node: NodeID?, _ root: NodeID?, in world: World) -> Bool {
        let targets = [node, root].compactMap { $0 }
        if targets.contains(where: { world.muted.contains(.node($0)) }) { return true }
        return targets.contains { world.nodes[$0].map { world.muted.contains(.project($0.project)) } ?? false }
    }
}
