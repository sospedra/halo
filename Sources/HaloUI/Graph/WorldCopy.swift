import Foundation
import HaloKit

extension World {
    /// The surface's copy of the World after one patch.
    public func applying(_ patch: WorldPatch) -> World {
        var next = self
        next.at = patch.at
        for node in patch.nodes { next.nodes[node.id] = node }
        for edge in patch.edges { next.edges[edge.id] = edge }
        for permission in patch.permissions { next.permissions[permission.id] = permission }
        for id in patch.removedNodes { next.nodes[id] = nil }
        for id in patch.removedEdges { next.edges[id] = nil }
        for id in patch.removedPermissions { next.permissions[id] = nil }
        if let usage = patch.usage { next.usage = usage }
        next.colors.merge(patch.colors) { _, new in new }
        next.providers.merge(patch.providers) { _, new in new }
        next.notices.merge(patch.notices) { _, new in new }
        next.settings.merge(patch.settings) { _, new in new }
        return next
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
