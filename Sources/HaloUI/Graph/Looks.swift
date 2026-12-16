import Foundation
import HaloKit

/// The published looks of nodes and lines. The composition root passes the one the charts publish.
public protocol LookSource: Sendable {
    func look(of node: Node) -> NodeLook
    func look(of edge: Edge) -> LineLook
}

extension ChartLooks: LookSource {}
