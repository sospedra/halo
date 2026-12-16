import Foundation
import HaloKit

/// The looks the window passes to every surface: the charts' own node and line looks, and the look of a
/// permission request, one per state of chart 2. Contract change C-2 moves the request looks into ChartLooks.
public struct ShellLooks: AskLookSource {
    static let asks: [StatePath: AskLook] = [
        "pending": .pending, "answered": .answered, "passed": .passed,
        "answeredElsewhere": .answeredElsewhere, "expired": .expired, "dropped": .dropped,
    ]

    private let charts = ChartLooks()

    public init() {}

    public func look(of node: Node) -> NodeLook { charts.look(of: node) }
    public func look(of edge: Edge) -> LineLook { charts.look(of: edge) }
    public func look(of permission: Permission) -> AskLook { Self.asks[permission.state] ?? .dropped }
}
