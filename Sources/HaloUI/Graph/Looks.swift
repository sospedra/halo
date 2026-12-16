import Foundation
import HaloKit

/// What a node looks like now. A chart publishes it, so the graph never reads a StatePath.
public enum NodeLook: Sendable, Hashable, CaseIterable {
    // Sessions, subagents and teammates
    case thinking, tool, needsYou, idle, sleeping, dormant
    // Processes
    case running, listening, exitedOK, exitedFailed
    // Connections
    case ready, calling, failing
    // Artifacts
    case fresh, settled, missing
    /// Ended or gone: the node fades out and leaves the graph.
    case gone
}

/// What a line looks like now. The Message chart publishes it for talks lines. Other lines stay steady.
public enum LineLook: Sendable, Hashable, CaseIterable {
    case steady, travelling, delivered, refused, undelivered
}

/// The published looks of nodes and lines. The composition root passes the one the charts publish.
public protocol LookSource: Sendable {
    func look(of node: Node) -> NodeLook
    func look(of edge: Edge) -> LineLook
}
