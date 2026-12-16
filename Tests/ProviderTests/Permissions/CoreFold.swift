import Foundation
import HaloKit

/// The core as a test runs it: the pure reducer over a World where Core is live and Halo owns notifications.
struct CoreFold: Sendable {
    static let provider = ProviderID("claude-code")

    var world: World
    private(set) var notices: [Notice] = []
    private var sequence = 0

    init() {
        world = World(at: .distantPast)
        world.core = "live"
        world.notices[Self.provider] = "haloOwns"
    }

    /// Takes a provider's events. The runtime absorbs each provider's caught-up report (decision 9.17).
    /// The person handed notifications to Halo (C7), so the harness's report that Claude Code notifies is left out.
    mutating func take(_ events: [Event]) {
        for event in events where !Self.skipped.contains(event.kind.name) { take(event) }
    }

    static let skipped: Set<String> = ["lifecycle", "agentNotifies"]

    @discardableResult
    mutating func take(_ event: Event) -> [Effect] {
        let (next, effects) = reduce(world, event)
        world = next
        for case .notify(let notice) in effects { notices.append(notice) }
        return effects
    }

    /// The notification surface: a pressed button becomes the intent of its notice, as a click.
    /// Returns the commands the reducer asks the provider for.
    mutating func press(_ action: NoticeAction, on posted: [Notice]) -> [Command] {
        guard let notice = posted.first(where: { $0.id == action.notice }), let id = notice.permission,
              let decision = Self.decision(action.choice) else { return [] }
        sequence += 1
        let intent = Intent.decide(id, decision)
        let event = Event(id: EventID("intent-\(sequence)"), at: world.at, provider: ProviderID("halo"),
                          subject: notice.node ?? NodeID("halo/core"), kind: .intent(intent, from: SurfaceID("notification")))
        return take(event).compactMap { effect in
            guard case .command(_, let command) = effect else { return nil }
            return command
        }
    }

    static func decision(_ choice: NoticeChoice) -> Decision? {
        switch choice {
        case .allow: .allow(confirmed: true)
        case .deny: .deny(message: nil, stop: false)
        case .open: nil
        }
    }
}

/// A notifier that shows nothing. A test presses its buttons.
final class FakeNotifier: Notifier, @unchecked Sendable {
    private let lock = NSLock()
    private var shown: [Notice] = []
    private let stream: AsyncStream<NoticeAction>
    private let continuation: AsyncStream<NoticeAction>.Continuation

    init() {
        (stream, continuation) = AsyncStream.makeStream(of: NoticeAction.self)
    }

    func post(_ notice: Notice) async {
        lock.withLock { shown.append(notice) }
    }

    func retract(_ id: NoticeID) async {
        lock.withLock { shown.removeAll { $0.id == id } }
    }

    func actions() -> AsyncStream<NoticeAction> { stream }

    var posted: [Notice] { lock.withLock { shown } }

    func press(_ action: NoticeAction) { continuation.yield(action) }

    func finish() { continuation.finish() }
}
