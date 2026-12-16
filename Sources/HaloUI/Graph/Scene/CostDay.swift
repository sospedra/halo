import Foundation
import HaloKit

/// Cost for "today": a caption shows what a session spent since the start of the day. The start of the day
/// costs come from the World at that moment, read from the hub once a day, and only while the setting asks for them.
/// A replay plays a recorded day, which has no today of its own, so its captions keep each session's whole cost.
@MainActor public final class CostDay {
    private let hub: any Hub
    private let calendar: Calendar
    private let follows: Bool
    private var day: Date?
    private var loading: Task<Void, Never>?

    public init(hub: any Hub, calendar: Calendar = .current, follows: Bool = true) {
        self.hub = hub
        self.calendar = calendar
        self.follows = follows
    }

    /// Loads the baseline of the scene's day when the scene shows today's cost and the day is new.
    public func follow(_ scene: GraphScene) {
        guard follows, scene.options.costFor == .today, scene.world.at != .distantPast else { return }
        let start = calendar.startOfDay(for: scene.world.at)
        guard start != day else { return }
        day = start
        loading?.cancel()
        loading = Task { [hub, weak scene] in
            guard let past = try? await hub.world(at: start), !Task.isCancelled else { return }
            scene?.costBaseline = Self.baseline(past)
        }
    }

    /// Waits for the load in flight, for tests.
    public func settle() async { await loading?.value }

    /// The cost of every node that had one at that moment.
    static func baseline(_ world: World) -> [NodeID: Decimal] {
        world.nodes.compactMapValues(\.facts.cost)
    }
}
