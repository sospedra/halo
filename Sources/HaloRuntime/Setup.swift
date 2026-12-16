import Foundation
import HaloKit

/// The runtime's side of chart 13 (§ 13. Setup step).
///
/// 1. At start, after each apply, and whenever a provider's link changes, every step a provider still lists
///    goes in as `lifecycle(.setupListed)` from that provider. Chart 13 starts it in missing, or takes an applied
///    step back to missing when someone removed the change by hand.
/// 2. When a step enters applying, the runtime calls the provider's `apply(step)`. When the step's switch is off,
///    it calls `apply(step.reverted)`.
/// 3. The answer goes back as `lifecycle(.setupApplied)` or `lifecycle(.setupFailed)` from that provider.
///
/// A step that a quit left in applying applies again at the next start.
public actor SetupWork {
    private let runtime: Runtime
    private let looks = ChartLooks()
    /// The newest step each provider listed, by World.setup key. An applied step keeps its last listing.
    private var known: [String: SetupStep] = [:]
    /// The keys each provider listed the last time it was asked.
    private var listed: Set<String> = []
    /// The steps in applying that this run already applies. A step leaves the set when it leaves applying,
    /// so a patch that arrives after the restore never applies the same change twice.
    private var handled: Set<String> = []

    public init(runtime: Runtime) {
        self.runtime = runtime
    }

    /// Runs until the runtime's patches end or the task that runs it is cancelled.
    public func run() async {
        let patches = runtime.patches()
        let restored = await runtime.world
        await list()
        await resume(restored)
        for await patch in patches { await observe(patch) }
    }

    /// The steps the providers list now, by World.setup key "<provider>/<step id>".
    /// A step missing here is in place, or no provider offers it.
    public func steps() -> [String: SetupStep] {
        known.filter { listed.contains($0.key) }
    }

    /// One patch: a step that entered applying, or a provider whose link changed.
    public func observe(_ patch: WorldPatch) async {
        for key in patch.setup.keys.sorted() {
            guard looks.look(ofSetup: patch.setup[key]) == .applying else {
                handled.remove(key)
                continue
            }
            await apply(key, on: patch.settings[SetupKey.setting(key)])
        }
        if !patch.providers.isEmpty { await list() }
    }

    // MARK: - Listing

    /// Asks every provider for its steps and feeds each one as listed.
    func list() async {
        await announce(await refresh())
    }

    /// Asks every provider for the steps it still lists, and keeps them.
    private func refresh() async -> [(ProviderID, SetupStep)] {
        var offers: [(ProviderID, SetupStep)] = []
        for provider in runtime.parts.providers.all {
            offers += await provider.setupSteps().map { (provider.id, $0) }
        }
        let keys = offers.map { SetupKey.make($0.0, $0.1.id) }
        for (key, offer) in zip(keys, offers) { known[key] = offer.1 }
        listed = Set(keys)
        return offers
    }

    private func announce(_ offers: [(ProviderID, SetupStep)]) async {
        for (provider, step) in offers { await feed(.setupListed(step: step.id), from: provider) }
    }

    private func resume(_ world: World) async {
        let left = world.setup.filter { looks.look(ofSetup: $0.value) == .applying }.keys.sorted()
        for key in left { await apply(key, on: nil) }
    }

    // MARK: - Applying

    /// Applies the step under `key` in the direction of its switch. `wanted` is the switch the patch set, if any.
    private func apply(_ key: String, on wanted: SettingValue?) async {
        guard handled.insert(key).inserted else { return }
        let provider = ProviderID(SetupKey.provider(key))
        let id = SetupKey.step(key)
        let switched = await switchValue(wanted, provider, id)
        let step = known[key] ?? SetupStep(id: id, title: id, change: "")
        let result = await outcome(of: switched ? step : step.reverted, by: provider)
        let offers = await refresh()
        await feed(result, from: provider)
        await announce(offers)
    }

    /// The switch of a step: the value the patch carried, else the one in the World. Absent means off.
    private func switchValue(_ wanted: SettingValue?, _ provider: ProviderID, _ id: String) async -> Bool {
        if let wanted { return wanted == .bool(true) }
        return await runtime.world.settings[Setup.key(provider, id)] == .bool(true)
    }

    private func outcome(of step: SetupStep, by id: ProviderID) async -> Lifecycle {
        guard let provider = runtime.parts.providers[id] else {
            return .setupFailed(step: step.id, reason: "No provider \(id.raw) runs in this Halo.")
        }
        do {
            try await provider.apply(step)
            return .setupApplied(step: step.id)
        } catch {
            return .setupFailed(step: step.id, reason: SetupKey.reason(error))
        }
    }

    private func feed(_ lifecycle: Lifecycle, from provider: ProviderID) async {
        let parts = runtime.parts
        let kind = EventKind.lifecycle(lifecycle)
        let event = Event(id: EventID("halo/setup/\(parts.newID())"), at: parts.scheduler.now(), provider: provider, subject: .core, kind: kind)
        await runtime.feed(event)
    }
}

/// The World.setup key of a step, "<provider>/<step id>". Provider ids hold no slash.
enum SetupKey {
    static func make(_ provider: ProviderID, _ step: String) -> String { "\(provider.raw)/\(step)" }

    /// The setting that holds the step's switch.
    static func setting(_ key: String) -> String { Setup.key(ProviderID(provider(key)), step(key)) }

    static func provider(_ key: String) -> String {
        String(key.prefix { $0 != "/" })
    }

    static func step(_ key: String) -> String {
        String(key.drop { $0 != "/" }.dropFirst())
    }

    /// One line for the switch: the error's own description when it has one.
    static func reason(_ error: any Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    }
}
