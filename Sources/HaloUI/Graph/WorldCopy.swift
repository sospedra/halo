import Foundation
import HaloKit

extension World {
    /// The surface's copy of the World after one patch.
    public func applying(_ patch: WorldPatch) -> World {
        var next = self
        next.apply(patch)
        return next
    }

    /// Takes one patch in place. The cost follows the patch, not the World.
    public mutating func apply(_ patch: WorldPatch) {
        at = patch.at
        for node in patch.nodes { nodes[node.id] = node }
        for edge in patch.edges { edges[edge.id] = edge }
        for permission in patch.permissions { permissions[permission.id] = permission }
        for id in patch.removedNodes { nodes[id] = nil }
        for id in patch.removedEdges { edges[id] = nil }
        for id in patch.removedPermissions { permissions[id] = nil }
        if let usage = patch.usage { self.usage = usage }
        colors.merge(patch.colors) { _, new in new }
        providers.merge(patch.providers) { _, new in new }
        notices.merge(patch.notices) { _, new in new }
        settings.merge(patch.settings) { _, new in new }
        if let muted = patch.muted { self.muted = muted }
        if let hidden = patch.hidden { self.hidden = hidden }
        if let parked = patch.parked { self.parked = parked }
    }
}

extension WorldPatch {
    /// The nodes this patch touches, with the ends of the edges it touches.
    public var touchedNodes: Set<NodeID> {
        var ids = Set(nodes.map(\.id)).union(removedNodes)
        for edge in edges {
            ids.insert(edge.from)
            ids.insert(edge.to)
        }
        return ids
    }
}
