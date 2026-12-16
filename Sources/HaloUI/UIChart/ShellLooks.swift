import Foundation
import HaloKit

/// The looks the window passes to every surface: the charts' node and line looks, and the request look
/// that chart 2 publishes, in the type the permission surfaces read.
public struct ShellLooks: AskLookSource {
    private let charts = ChartLooks()

    public init() {}

    public func look(of node: Node) -> NodeLook { charts.look(of: node) }
    public func look(of edge: Edge) -> LineLook { charts.look(of: edge) }

    public func look(of permission: Permission) -> AskLook {
        switch charts.look(of: permission) {
        case .pending: .pending
        case .answered: .answered
        case .passed: .passed
        case .answeredElsewhere: .answeredElsewhere
        case .expired: .expired
        case .dropped: .dropped
        }
    }
}
