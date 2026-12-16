import Foundation
import HaloKit
import HaloUI

/// The looks of the charts as tests read them. The node looks are the published ones.
/// The request looks follow chart 2's state names, as the composition root's table will.
struct TestLooks: AskLookSource {
    static let asks: [StatePath: AskLook] = [
        "pending": .pending, "answered": .answered, "passed": .passed,
        "answeredElsewhere": .answeredElsewhere, "expired": .expired, "dropped": .dropped,
    ]

    func look(of node: Node) -> NodeLook { ChartLooks().look(of: node) }
    func look(of edge: Edge) -> LineLook { ChartLooks().look(of: edge) }
    func look(of permission: Permission) -> AskLook { Self.asks[permission.state] ?? .dropped }
}

/// The needs-you board: auth-statechart asks for a risky rm -rf, web-perf asks to fetch a page.
enum NeedsYou {
    static let auth = NodeID("claude-code/session/35a81cc88f3a")
    static let perf = NodeID("claude-code/session/3137d47c5667")
    static let risky = PermissionID("claude-code/permission/auth-0520")
    static let fetch = PermissionID("claude-code/permission/perf-0521")
    static let claude = ProviderID("claude-code")
}

/// The core as a surface test runs it: the pure reducer, one intent at a time.
struct Core {
    var world: World
    private var sequence = 0

    init(_ world: World) { self.world = world }

    /// Sends an intent from a surface. Returns the effects, with the patch the hub would publish.
    mutating func send(_ intent: Intent, from surface: String = "window") -> [Effect] {
        sequence += 1
        let event = Event(id: EventID("intent-\(sequence)"), at: world.at.addingTimeInterval(1), provider: ProviderID("halo"),
                          subject: NodeID("halo/core"), kind: .intent(intent, from: SurfaceID(surface)))
        return take(event)
    }

    mutating func take(_ event: Event) -> [Effect] {
        let (next, effects) = reduce(world, event)
        world = next
        return effects
    }
}

extension [Effect] {
    var commands: [Command] {
        compactMap { if case .command(_, let command) = $0 { command } else { nil } }
    }

    var patch: WorldPatch? {
        lazy.compactMap { if case .publish(let patch) = $0 { patch } else { nil } }.first
    }

    var notices: [Notice] {
        compactMap { if case .notify(let notice) = $0 { notice } else { nil } }
    }
}

/// A notifier that shows nothing, for the answering notifier to wrap.
final class SilentNotifier: Notifier, @unchecked Sendable {
    private let lock = NSLock()
    private var shown: [NoticeID] = []
    private let stream: AsyncStream<NoticeAction>
    private let continuation: AsyncStream<NoticeAction>.Continuation

    init() { (stream, continuation) = AsyncStream.makeStream(of: NoticeAction.self) }

    func post(_ notice: Notice) async { lock.withLock { shown.append(notice.id) } }
    func retract(_ id: NoticeID) async { lock.withLock { shown.removeAll { $0 == id } } }
    func actions() -> AsyncStream<NoticeAction> { stream }

    var posted: [NoticeID] { lock.withLock { shown } }
    func press(_ action: NoticeAction) { continuation.yield(action) }
    func finish() { continuation.finish() }
}

/// A tool input as JSON bytes.
func input(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object)
}
