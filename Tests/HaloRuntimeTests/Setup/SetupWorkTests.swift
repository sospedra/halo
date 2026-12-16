import Foundation
import HaloKit
import HaloRuntime
import XCTest

/// Chart 13 through the runtime: a listed step starts in missing, an approved step reaches the provider's
/// apply, a switch turned off reaches apply of the reverted step, and a failure keeps its reason.
final class SetupWorkTests: RuntimeTestCase {
    let hooks = "claude-code/hooks"
    let looks = ChartLooks()

    func test_approvedSetupStepCallsApply() async throws {
        let (runtime, provider, work) = try await running()
        try await until(runtime, hooks, .missing)
        _ = await runtime.send(.set(Setting(key: "setup.\(hooks)", value: .bool(true))), from: SurfaceID("window"))
        let applied = await provider.applied.next()
        XCTAssertEqual(applied.map(\.id), ["hooks"])
        XCTAssertEqual(applied.map(\.undoes), [false])
        try await until(runtime, hooks, .applied)
        await stop(runtime, work)
    }

    func test_switchedOffStepCallsApplyOfTheRevertedStep() async throws {
        let (runtime, provider, work) = try await running()
        try await until(runtime, hooks, .missing)
        await set(hooks, true, runtime)
        try await until(runtime, hooks, .applied)
        await set(hooks, false, runtime)
        let calls = await provider.applied.next(2)
        XCTAssertEqual(calls.map(\.undoes), [false, true])
        try await until(runtime, hooks, .missing)
        await stop(runtime, work)
    }

    func test_declinedStepNeverReachesApply() async throws {
        let (runtime, provider, work) = try await running()
        try await until(runtime, hooks, .missing)
        await set(hooks, false, runtime)
        await set("claude-code/statusLine", true, runtime)
        let calls = await provider.applied.next()
        XCTAssertEqual(calls.map(\.id), ["statusLine"])
        try await until(runtime, hooks, .declined)
        await stop(runtime, work)
    }

    func test_failedApplyKeepsItsReason() async throws {
        let (runtime, _, work) = try await running(failing: true)
        try await until(runtime, hooks, .missing)
        await set(hooks, true, runtime)
        try await until(runtime, hooks, .failed)
        let reason = await runtime.world.setupReasons[hooks]
        XCTAssertEqual(reason, "settings.json is read-only")
        await stop(runtime, work)
    }

    func test_listedStepsAreOfferedUntilApplied() async throws {
        let (runtime, _, work) = try await running()
        try await until(runtime, "claude-code/statusLine", .missing)
        let offered = await work.0.steps()
        XCTAssertEqual(offered.keys.sorted(), ["claude-code/hooks", "claude-code/statusLine"])
        await set(hooks, true, runtime)
        try await until(runtime, hooks, .applied)
        let left = await work.0.steps()
        XCTAssertEqual(left.keys.sorted(), ["claude-code/statusLine"])
        await stop(runtime, work)
    }

    // MARK: - Support

    func running(failing: Bool = false) async throws -> (Runtime, SetupProvider, (SetupWork, Task<Void, Never>)) {
        let provider = SetupProvider(failing: failing)
        var parts = parts(try journal(), reduce: HaloKit.reduce)
        parts.providers = ProviderRegistry([provider])
        let runtime = try await started(parts)
        let work = SetupWork(runtime: runtime)
        let task = Task { await work.run() }
        return (runtime, provider, (work, task))
    }

    func set(_ key: String, _ on: Bool, _ runtime: Runtime) async {
        _ = await runtime.send(.set(Setting(key: "setup.\(key)", value: .bool(on))), from: SurfaceID("window"))
    }

    func stop(_ runtime: Runtime, _ work: (SetupWork, Task<Void, Never>)) async {
        work.1.cancel()
        await runtime.stop()
    }

    /// Waits, patch by patch, until the step under `key` shows the look.
    func until(_ runtime: Runtime, _ key: String, _ look: SetupLook) async throws {
        var patches = runtime.patches().makeAsyncIterator()
        while looks.look(ofSetup: await runtime.world.setup[key]) != look {
            guard await patches.next() != nil else { throw CancellationError() }
        }
    }
}

/// An agent that lists the hooks and status line steps until each is applied, and records every apply.
final class SetupProvider: AgentProvider, @unchecked Sendable {
    struct Failure: LocalizedError {
        var errorDescription: String? { "settings.json is read-only\nat ~/.claude" }
    }

    let id = ProviderID("claude-code")
    let applied = Inbox<SetupStep>()
    private let failing: Bool
    private let lock = NSLock()
    private var installed: Set<String> = []

    init(failing: Bool) { self.failing = failing }

    var displayName: String { "Setup fake" }
    var capabilities: Capabilities { [] }
    func events() -> AsyncStream<Event> { AsyncStream { _ in } }
    func perform(_ command: Command) async -> CommandResult { .unsupported }
    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] { [] }
    func owner(of process: ProcessSighting) -> NodeID? { nil }
    func health() async -> [Check] { [] }

    func setupSteps() async -> [SetupStep] {
        let done = lock.withLock { installed }
        return ["hooks", "statusLine"].filter { !done.contains($0) }.map { SetupStep(id: $0, title: $0, change: "change \($0)") }
    }

    func apply(_ step: SetupStep) async throws {
        applied.put(step)
        if failing { throw Failure() }
        lock.withLock {
            if step.undoes { installed.remove(step.id) } else { installed.insert(step.id) }
        }
    }
}
