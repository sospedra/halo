import Foundation
import HaloClaudeCode
import HaloFixtures
import HaloKit
import XCTest

/// The provider contract suite (§ Testing and acceptance): the checks every AgentProvider passes,
/// whatever its agent. A second provider runs the same suite and needs nothing new in HaloKit or HaloUI.
struct ProviderContract {
    let provider: any AgentProvider
    let events: [Event]

    static let commands: [(Command, Capabilities)] = [
        (.decide(PermissionID("contract/permission"), .pass), .permissions),
        (.deliver(NodeID("contract/node"), text: "contract"), .chat),
        (.start(ProjectID("/Users/dev/code/lantern"), prompt: "contract", name: nil), .start),
        (.resume(NodeID("contract/node"), prompt: nil), .resume),
        (.interrupt(NodeID("contract/node")), .interrupt),
        (.ownNotifications(true), .notifications),
    ]

    func problems() async -> [String] {
        let events = eventProblems()
        let commands = await commandProblems()
        let surfaces = await surfaceProblems()
        let setup = await setupProblems()
        return events + commands + surfaces + setup
    }

    /// Legal sequences per node, unique ids, and events a store can keep.
    func eventProblems() -> [String] {
        let empty = events.isEmpty ? ["no events"] : []
        return empty + Legality.contractProblems(in: events) + Legality.storageProblems(in: events)
    }

    /// A command the provider has no capability for answers unsupported.
    func commandProblems() async -> [String] {
        var found: [String] = []
        for (command, capability) in Self.commands where !provider.capabilities.contains(capability) {
            let result = await provider.perform(command)
            if result != .unsupported { found.append("\(command) without its capability gave \(result)") }
        }
        return found
    }

    func surfaceProblems() async -> [String] {
        var found: [String] = provider.displayName.isEmpty ? ["no display name"] : []
        if provider.owner(of: ProcessSighting(pid: 1, command: "launchd", change: .new)) != nil {
            found.append("claims a process with no agent in its environment")
        }
        let items = (try? await provider.transcript(NodeID("contract/unknown"), Page())) ?? []
        if !items.isEmpty { found.append("a transcript for an unknown node") }
        let checks = await provider.health()
        if checks.isEmpty || checks.contains(where: { $0.name.isEmpty }) { found.append("health without named checks") }
        if Set(checks.map(\.name)).count != checks.count { found.append("health repeats a check") }
        return found
    }

    /// Each step applies alone, leaves the list once applied, and comes back once reverted.
    func setupProblems() async -> [String] {
        let steps = await provider.setupSteps()
        var found = Set(steps.map(\.id)).count == steps.count ? [] : ["setup steps repeat an id"]
        for step in steps {
            do {
                try await provider.apply(step)
                if await provider.setupSteps().contains(where: { $0.id == step.id }) { found.append("\(step.id) listed after apply") }
                try await provider.apply(step.reverted)
                if await !provider.setupSteps().contains(where: { $0.id == step.id }) { found.append("\(step.id) missing after revert") }
            } catch {
                found.append("\(step.id) failed: \(error)")
            }
        }
        return found
    }
}

final class ContractTests: XCTestCase {
    func test_R18_contractSuiteRunsOnBothProviders() async throws {
        let fixture = try await fixtureRun()
        let fixtureProblems = await fixture.problems()
        XCTAssertEqual(fixtureProblems, [], "FixtureProvider")
        let harness = try ProviderHarness()
        let claudeCode = try await claudeCodeRun(harness)
        let claudeProblems = await claudeCode.problems()
        XCTAssertEqual(claudeProblems, [], "ClaudeCodeProvider")
        XCTAssertEqual(Legality.problems(in: claudeCode.events), [], "the Session chart and decision 9.4")
        XCTAssertTrue(claudeCode.events.allSatisfy { $0.provider == harness.provider.id })
        await harness.stop()
    }

    /// FixtureProvider on the recorded event log of a busy day.
    func fixtureRun() async throws -> ProviderContract {
        let provider = FixtureProvider(log: Fixture.root.appending(path: "Fixtures/logs/busy-day.jsonl"), speed: .instant)
        var events: [Event] = []
        for await event in provider.events() { events.append(event) }
        return ProviderContract(provider: provider, events: events)
    }

    /// ClaudeCodeProvider on the recorded hook payloads of a busy day, posted to its hook server in order.
    /// Its events match the mapping table's own replay of the same payloads, kind for kind.
    func claudeCodeRun(_ harness: ProviderHarness) async throws -> ProviderContract {
        try await harness.start()
        let start = harness.events.count
        let recorded = try Fixture.busyDay()
        var mapper = HookMapper()
        var fallbacks = ReadingFallbacks()
        let expected = fallbacks.pass(recorded.flatMap { mapper.map($0.payload, at: $0.at, route: $0.viaCommand ? .command(Launch()) : .http) })
        let held = try await post(recorded, to: harness)
        try await harness.waitFor("every hook", timeout: .seconds(10)) { $0.count - start >= expected.count }
        for request in held {
            let reply = await request.value
            XCTAssertEqual(reply?.status, 204)
        }
        let events = Array(harness.events.dropFirst(start))
        XCTAssertEqual(events.map(\.kind.name), expected.map(\.kind.name))
        return ProviderContract(provider: harness.provider, events: harness.events)
    }

    /// Posts each payload. A PermissionRequest is held, so the next one waits until it is mapped.
    func post(_ recorded: [Fixture.Recorded], to harness: ProviderHarness) async throws -> [Task<LocalHTTP.Reply?, Never>] {
        var held: [Task<LocalHTTP.Reply?, Never>] = []
        for record in recorded {
            let text = String(decoding: record.payload, as: UTF8.self)
            if record.viaCommand {
                _ = try harness.http.send("POST", "/s/\(harness.token)", body: record.payload)
            } else if text.contains("\"PermissionRequest\"") {
                let blocked = harness.events.filter { $0.kind.name == "blocked" }.count
                held.append(harness.postHeld(record.payload))
                try await harness.waitFor("blocked") { $0.filter { $0.kind.name == "blocked" }.count > blocked }
            } else {
                XCTAssertEqual(try harness.post(record.payload).status, 204)
            }
        }
        return held
    }
}
