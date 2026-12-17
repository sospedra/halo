import Foundation
import HaloKit
import HaloUI

/// A hub that works as the runtime's loop does: one World, each intent stamped as an event of provider "halo",
/// reduced by the real reducer, and each published patch sent to every subscriber.
///
/// While it holds, Core stores what it reduces and the patches wait, as they wait behind the patches of the
/// first scan in a window that applies them one by one.
final class LoopHub: Hub, @unchecked Sendable {
    private let lock = NSLock()
    private var current: World
    private var count = 0
    private var listeners: [AsyncStream<WorldPatch>.Continuation] = []
    private var holding = false
    private var held: [WorldPatch] = []
    /// When set, the hub refuses every intent with this reason.
    private var refusal: String?

    init(_ world: World) { current = world }

    func world() async -> World { lock.withLock { current } }

    func patches() -> AsyncStream<WorldPatch> {
        let (stream, continuation) = AsyncStream.makeStream(of: WorldPatch.self)
        lock.withLock { listeners.append(continuation) }
        return stream
    }

    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult {
        if let refusal = lock.withLock({ refusal }) { return .refused(refusal) }
        publish(lock.withLock { step(.intent(intent, from: surface)) })
        return .accepted
    }

    func hold() { lock.withLock { holding = true } }

    func refuse(_ reason: String) { lock.withLock { refusal = reason } }

    /// Sends the oldest patch that waits. False when none waits.
    @discardableResult
    func releaseNext() -> Bool {
        let (next, heard) = lock.withLock { (held.isEmpty ? nil : held.removeFirst(), listeners) }
        guard let next else { return false }
        for listener in heard { listener.yield(next) }
        return true
    }

    /// Sends every patch that waits, in order, and holds no more.
    func release() {
        lock.withLock { holding = false }
        while releaseNext() {}
    }

    private func publish(_ patches: [WorldPatch]) {
        let heard = lock.withLock { () -> [AsyncStream<WorldPatch>.Continuation] in
            guard holding else { return listeners }
            held += patches
            return []
        }
        for patch in patches { for listener in heard { listener.yield(patch) } }
    }

    private func step(_ kind: EventKind) -> [WorldPatch] {
        count += 1
        return step(Event(id: EventID("halo/\(kind.name)/\(count)"), at: current.at, provider: ProviderID("halo"), subject: NodeID("halo/core"), kind: kind))
    }

    private func step(_ event: Event) -> [WorldPatch] {
        let (next, effects) = reduce(current, event)
        current = next
        return effects.compactMap { effect in
            if case .publish(let patch) = effect { patch } else { nil }
        }
    }

    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func world(at moment: Date) async throws -> World { lock.withLock { current } }
    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] { [] }
    func health() async -> [ProviderID: [Check]] { [:] }
}

/// The window around the onboarding as the app wires it: the feed puts the hub's patches into the scene and
/// the model, and the guide sends its intents through the feed.
@MainActor final class LiveRig {
    let hub: LoopHub
    let model = ShellModel(looks: ShellLooks())
    let scene: GraphScene
    let feed: HubFeed
    let guide: OnboardingGuide
    private var following: Task<Void, Never>?

    init(_ world: World, listed: [String: SetupStep] = [:]) async {
        var system = OnboardingSystem.quiet
        system.steps = { listed }
        let hub = LoopHub(world)
        let feed = HubFeed(scene: Scenes.scene(world), model: model, hub: hub)
        self.hub = hub
        self.feed = feed
        scene = feed.scene
        guide = OnboardingGuide(model: model, window: Self.window(model, feed), system: system)
        await feed.load()
        let guide = guide
        feed.onPatch = { guide.observe($0) }
        following = Task { await feed.follow() }
    }

    static func window(_ model: ShellModel, _ feed: HubFeed) -> OnboardingWindow {
        OnboardingWindow(handle: { model.handle($0) }, send: { feed.send($0, from: SurfaceID("window")) })
    }

    func stop() { following?.cancel() }
}
