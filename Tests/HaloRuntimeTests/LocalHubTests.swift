import Foundation
import HaloFixtures
import HaloKit
import HaloRuntime
import XCTest

final class LocalHubTests: RuntimeTestCase {
    private let node = NodeID("claude-code/session/a")

    func test_sendWrapsTheIntentAsAnEventAboutItsNode() async throws {
        let journal = try journal()
        let hub = LocalHub(try await started(parts(journal)))

        let result = await hub.send(.rename(node, "gauge"), from: SurfaceID("window"))
        XCTAssertEqual(result, .accepted)
        await hub.runtime.flush()
        let sent = try await stored(journal).last
        XCTAssertEqual(sent?.kind, .intent(.rename(node, "gauge"), from: SurfaceID("window")))
        XCTAssertEqual(sent?.subject, node)
        XCTAssertEqual(sent?.provider, ProviderID("halo"))
        XCTAssertEqual(sent?.id.raw, "halo/intent/4")
    }

    /// Decision 9.22: the hub asks every registered provider, and the app reports its own checks under "halo".
    func test_healthAsksEveryProviderAndTheApp() async throws {
        var parts = parts(try journal())
        let missing = URL(filePath: NSTemporaryDirectory()).appending(path: "no-such-log-\(UUID().uuidString).jsonl")
        parts.providers = ProviderRegistry([FakeProvider("one"), FixtureProvider(log: missing, id: ProviderID("two"))])
        let permission = Check(name: "notification permission", passed: true, detail: "notifications are allowed")
        let hub = LocalHub(try await started(parts), appChecks: { [permission] })

        let health = await hub.health()
        XCTAssertEqual(Set(health.keys), [ProviderID("one"), ProviderID("two"), ProviderID("halo")])
        XCTAssertEqual(health[ProviderID("one")], [])
        XCTAssertEqual(health[ProviderID("two")]?.map(\.passed), [false])
        XCTAssertEqual(health[ProviderID("halo")], [permission])
    }

    func test_aDecisionIsAboutTheAgentThatAsked() async throws {
        let journal = try journal()
        var parts = parts(journal)
        let permission = PermissionID("claude-code/permission/p1")
        let call = ToolCall(id: ToolCallID("t1"), tool: "Bash", verb: .run, summary: "npm test")
        parts.initial.permissions[permission] = Permission(id: permission, node: node, call: call, risk: .low, state: "pending", since: day0)
        let hub = LocalHub(try await started(parts))

        _ = await hub.send(.decide(permission, .allow(confirmed: true)), from: SurfaceID("notification"))
        await hub.runtime.flush()
        let sent = try await stored(journal).last
        XCTAssertEqual(sent?.subject, node)
    }

    func test_aHubWithAStoppedRuntimeRefusesIntents() async throws {
        let hub = LocalHub(try await started(parts(try journal())))
        await hub.runtime.stop()

        let result = await hub.send(.rename(node, "gauge"), from: SurfaceID("cli"))
        XCTAssertEqual(result, .refused("Halo is not running"))
    }

    func test_worldAndPatchesComeFromTheRuntime() async throws {
        let hub = LocalHub(try await started(parts(try journal())))
        var patches = hub.patches().makeAsyncIterator()

        await hub.runtime.feed(event("e1", at: minutes(3)))
        let applied = await patches.applied { _ in true }
        XCTAssertEqual(applied, "e1")
        let world = await hub.world()
        XCTAssertEqual(world.at, minutes(3))
    }

    func test_transcriptComesFromTheProviderOfTheNode() async throws {
        var provider = FakeProvider("claude-code")
        provider.items = [TranscriptItem(id: "u1", at: day0, role: .user, text: "build the gauge")]
        var parts = parts(try journal())
        parts.providers = ProviderRegistry([provider])
        parts.initial.nodes[node] = Node(id: node, kind: .session, provider: ProviderID("claude-code"), project: ProjectID("~/code/halo"), name: "halo-core", state: "live.idle", since: day0)
        let hub = LocalHub(try await started(parts))

        let items = try await hub.transcript(node, Page())
        XCTAssertEqual(items, provider.items)
        do {
            _ = try await hub.transcript(NodeID("claude-code/session/gone"), Page())
            XCTFail("expected a failure")
        } catch let failure as LocalHub.Failure {
            XCTAssertEqual(failure, .unknownNode(NodeID("claude-code/session/gone")))
        }
    }

    func test_R9_worldAtAMomentIsTheReplayUpToThatMoment() async throws {
        let journal = try journal()
        let hub = LocalHub(try await started(parts(journal)))
        let runtime = hub.runtime
        await runtime.feed(event("e1", at: minutes(1)))
        await runtime.feed(event("tick", at: minutes(2), .timer(TimerID(chart: "core", instance: "core", name: "snapshot"))))
        await runtime.feed(event("e3", at: minutes(3)))
        await runtime.feed(event("e4", at: minutes(4)))

        let past = try await hub.world(at: minutes(3.5))
        let events = try await stored(journal).filter { $0.at <= minutes(3.5) }
        XCTAssertEqual(past, replay(events, onto: World(at: .distantPast), with: ledger))
        XCTAssertEqual(Tally.ids(of: past).suffix(3), ["e1", "tick", "e3"])
    }

    func test_R9_eventsInARangeIncludeTheOnesNotFlushedYet() async throws {
        let hub = LocalHub(try await started(parts(try journal())))
        await hub.runtime.feed(event("e1", at: minutes(1)))
        await hub.runtime.feed(event("e2", at: minutes(2), about: "claude-code/session/b"))

        let events = try await hub.events(in: DateInterval(start: minutes(0.5), end: minutes(5)), about: node)
        XCTAssertEqual(events.map(\.id.raw), ["e1"])
    }
}
