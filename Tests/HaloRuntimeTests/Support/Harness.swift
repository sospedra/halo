import Foundation
import HaloKit
import HaloRuntime
import HaloSystem
import XCTest

let day0 = Date(timeIntervalSince1970: 1_797_292_800)  // 2026-12-15 00:00 UTC

func minutes(_ count: Double) -> Date { day0.addingTimeInterval(count * 60) }

func event(_ id: String, at: Date = day0, about subject: String = "claude-code/session/a", _ kind: EventKind = .unblocked) -> Event {
    Event(id: EventID(id), at: at, provider: ProviderID("claude-code"), subject: NodeID(subject), kind: kind)
}

/// `HaloKit.reduce`, plus a trail of every event id it applied, in order, kept in the World's settings.
/// A replay that skips, repeats or reorders an event leaves another trail. The M2 checks run on it.
let tally: Reduce = { world, event in
    var (next, effects) = HaloKit.reduce(world, event)
    next.settings[Tally.key] = Tally.appending(event, to: world)
    return (next, effects)
}

/// A reducer for the runtime's own tests, the same before and after the real reducer lands.
/// It persists the event, keeps the trail, and publishes a patch that names the event.
let ledger: Reduce = { world, event in
    var next = world
    next.at = event.at
    next.settings[Tally.key] = Tally.appending(event, to: world)
    return (next, [.persist(event), .publish(Tally.patch(for: event))])
}

/// `ledger`, plus the effects a test asks for after given events.
func scripted(_ script: @escaping @Sendable (Event) -> [Effect]) -> Reduce {
    { world, event in
        let (next, effects) = ledger(world, event)
        return (next, effects + script(event))
    }
}

enum Tally {
    static let key = "test.trail"
    static let mark = PermissionID("test.event")

    static func ids(of world: World) -> [String] {
        guard case .text(let trail) = world.settings[key] else { return [] }
        return trail.split(separator: ",").map(String.init)
    }

    static func appending(_ event: Event, to world: World) -> SettingValue {
        .text((ids(of: world) + [event.id.raw]).joined(separator: ","))
    }

    static func patch(for event: Event) -> WorldPatch {
        var patch = WorldPatch(at: event.at)
        patch.hints[mark] = event.id.raw
        return patch
    }
}

extension AsyncStream<WorldPatch>.Iterator {
    /// Waits for the patch of the next applied event whose id passes the test, and returns that id.
    mutating func applied(where test: (String) -> Bool) async -> String? {
        while let patch = await next() {
            if let id = patch.hints[Tally.mark], test(id) { return id }
        }
        return nil
    }
}

/// A runtime on a real store in a fresh temporary folder, with a manual clock and no flush timer.
class RuntimeTestCase: XCTestCase {
    var folder: URL!
    var scheduler: ManualScheduler!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "halo-runtime-\(UUID().uuidString)")
        scheduler = ManualScheduler(now: day0)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    var file: URL { folder.appending(path: "halo.db") }

    func journal() throws -> RecordingJournal { RecordingJournal(try SQLiteStore(at: file)) }

    func parts(_ journal: any Journal, reduce: @escaping Reduce = ledger) -> Runtime.Parts {
        var parts = Runtime.Parts(reduce: reduce, journal: journal, scheduler: scheduler)
        parts.flushDelay = nil
        parts.newID = Counter().next
        return parts
    }

    func started(_ parts: Runtime.Parts) async throws -> Runtime {
        let runtime = Runtime(parts)
        try await runtime.start()
        return runtime
    }

    /// Every stored event, in the order it arrived.
    func stored(_ journal: any Journal) async throws -> [Event] {
        try await journal.events(after: nil, limit: .max)
    }
}

/// Ids that count up, so a test reads them.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private let prefix: String
    private var value = 0

    init(prefix: String = "") { self.prefix = prefix }

    func next() -> String {
        lock.withLock {
            value += 1
            return "\(prefix)\(value)"
        }
    }
}
