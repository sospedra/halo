import HaloKit
import SwiftUI

/// The permission surfaces' copy of the World: pending requests, questions and plans, and chart 2's passing hints.
/// Every surface reads its rows here and answers through `send`, which the window points at the hub.
@MainActor @Observable public final class AskBoard {
    public private(set) var world: World
    /// Hints chart 2 published, such as "This command needs a click or ⌥⌘↩". A hint lasts while its request pends.
    public private(set) var hints: [PermissionID: String] = [:]
    @ObservationIgnored public let looks: any AskLookSource
    @ObservationIgnored public var send: @MainActor (Intent) -> Void

    public init(looks: any AskLookSource, world: World = World(at: .distantPast), send: @escaping @MainActor (Intent) -> Void = { _ in }) {
        self.looks = looks
        self.world = world
        self.send = send
    }

    /// Shows a whole World, such as the first one from the hub.
    public func show(_ next: World) {
        world = next
        keepHints()
    }

    /// Applies one patch from the hub, with its hints.
    public func apply(_ patch: WorldPatch) {
        world = world.applying(patch)
        hints.merge(patch.hints) { _, new in new }
        keepHints()
    }

    /// Every pending request, oldest first: the menu bar rows.
    public var requests: [AskRow] { Asks.pending(world, looks, hints: hints) }

    /// The newest pending request of a node: its node card and its inspector card.
    public func request(of node: NodeID) -> AskRow? {
        requests.last { $0.node == node }
    }

    /// The questions and plan approvals that wait in a terminal.
    public var waits: [WaitRow] { Asks.waits(world, looks) }

    public func wait(of node: NodeID) -> WaitRow? {
        waits.first { $0.node == node }
    }

    /// Requests the terminal answered in the last few seconds.
    public func answeredElsewhere(now: Date) -> [AskRow] {
        Asks.answeredElsewhere(world, looks, now: now)
    }

    public func decide(_ id: PermissionID, _ decision: Decision) {
        send(.decide(id, decision))
    }

    /// K9 to K11. True when the key reached a pending request.
    @discardableResult
    public func press(_ keys: String, card: PermissionID?, focused: NodeID?) -> Bool {
        guard let intent = PermissionKeys.intent(keys, card: card, focused: focused, in: requests) else { return false }
        send(intent)
        return true
    }

    private func keepHints() {
        let open = Set(requests.map(\.id))
        hints = hints.filter { open.contains($0.key) }
    }
}

/// Feeds a board from a hub, as GraphFeed feeds the scene: the World, then every patch.
@MainActor public final class AskFeed {
    public let board: AskBoard
    private let hub: any Hub

    /// Points the board's answers at the hub, from the surface that shows it.
    public init(board: AskBoard, hub: any Hub, surface: SurfaceID) {
        self.board = board
        self.hub = hub
        board.send = { intent in Task { _ = await hub.send(intent, from: surface) } }
    }

    /// Runs until the hub's patch stream ends.
    public func run() async {
        board.show(await hub.world())
        for await patch in hub.patches() {
            board.apply(patch)
        }
    }
}
