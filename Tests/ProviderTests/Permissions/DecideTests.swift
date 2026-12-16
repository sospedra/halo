import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

final class DecideTests: XCTestCase {
    /// Decision 9.20: the provider notes each request's rule suggestion, so allowAlways sends it back to Claude Code.
    func test_allowAlwaysCarriesTheRuleSuggestion() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        try await HeldRequest.hook(harness)
        _ = try harness.post(Fixture.hook("PreToolUse"))
        let suggestions: [[String: Any]] = [
            ["type": "addDirectories", "directories": ["/Users/dev/code/lantern"], "destination": "session"],
            ["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": "touch:*"]], "behavior": "allow", "destination": "localSettings"],
        ]
        let request = try Fixture.hook("PermissionRequest").edited(["session_id": Self.lanternSession, "permission_suggestions": suggestions])
        let reply = harness.postHeld(request)
        try await harness.waitFor("blocked") { $0.contains { $0.kind.name == "blocked" } }
        let id = try XCTUnwrap(harness.events.lazy.compactMap(\.permissionID).first)
        let result = await harness.provider.perform(.decide(id, .allowAlways))
        XCTAssertEqual(result, .done)
        let verdict = try Verdict(await reply.value)
        XCTAssertEqual(verdict.behavior, "allow")
        let updates = try XCTUnwrap(verdict.decision["updatedPermissions"] as? [[String: Any]])
        XCTAssertEqual(updates.map { $0["type"] as? String }, ["addRules"])
        let rules = try XCTUnwrap(updates.first?["rules"] as? [[String: Any]])
        XCTAssertEqual(rules.first?["ruleContent"] as? String, "touch:*")
        await harness.stop()
    }

    /// Contract C-2: the request and the Permission the reducer keeps carry the compact tool input.
    func test_permissionCarriesCompactToolInput() throws {
        var mapper = HookMapper()
        let at = Date(timeIntervalSince1970: 1_797_445_000)
        var events = mapper.map(try Fixture.hook("PreToolUse"), at: at)
        events += mapper.map(try Fixture.hook("PermissionRequest").edited(["session_id": Self.lanternSession]), at: at.addingTimeInterval(1))
        let compact = #"{"command":"touch perm-probe.txt && echo made","description":"Create perm-probe.txt and print confirmation"}"#
        let request = try XCTUnwrap(events.lazy.compactMap { event -> PermissionRequest? in
            guard case .blocked(.permission(let request)) = event.kind else { return nil }
            return request
        }.first)
        XCTAssertEqual(request.input, compact)
        let world = events.reduce(World(at: .distantPast)) { reduce($0, $1).0 }
        XCTAssertEqual(world.permissions[request.id]?.input, compact)
    }

    static let lanternSession = "34ad9b6b-5874-4e57-9661-f3773dbdfe8e"

    /// R3 and M6: Allow on a notification reaches Claude Code within 200 ms. The notification surface turns the
    /// pressed button into the intent of its notice, the reducer turns the intent into a command, and the provider
    /// answers the held request over real HTTP.
    func test_R3_notificationAllowAnswersWithin200ms() async throws {
        let asked = try await HeldRequest.open()
        var core = CoreFold()
        core.take(asked.harness.events)
        let notifier = FakeNotifier()
        for notice in core.notices { await notifier.post(notice) }
        let notice = try XCTUnwrap(notifier.posted.first { $0.permission == asked.id })
        XCTAssertEqual(notice.choices, [.allow, .deny])
        let surface = Task { [core] in
            var core = core
            for await action in notifier.actions() {
                for command in core.press(action, on: notifier.posted) { _ = await asked.harness.provider.perform(command) }
            }
        }
        let start = ContinuousClock.now
        notifier.press(NoticeAction(notice: notice.id, choice: .allow))
        let reply = await asked.reply.value
        let elapsed = ContinuousClock.now - start
        print("R3 notification allow to hook reply: \(elapsed)")
        XCTAssertLessThan(elapsed, .milliseconds(200))
        XCTAssertEqual(reply?.status, 200)
        XCTAssertEqual(try Verdict(reply).behavior, "allow")
        notifier.finish()
        surface.cancel()
        await asked.harness.stop()
    }

    func test_C6_allowRepliesBehaviorAllow() async throws {
        let asked = try await HeldRequest.open()
        let result = await asked.harness.provider.perform(.decide(asked.id, .allow(confirmed: true)))
        let reply = await asked.reply.value
        XCTAssertEqual(result, .done)
        XCTAssertEqual(reply?.status, 200)
        let verdict = try Verdict(reply)
        XCTAssertEqual(verdict.event, "PermissionRequest")
        XCTAssertEqual(verdict.behavior, "allow")
        XCTAssertNil(verdict.decision["updatedPermissions"])
        await asked.harness.stop()
    }

    /// Decision 9.5: the recorded request suggests addDirectories and setMode, no rule. Always allow then allows once.
    func test_C6_allowAlwaysWithNoRuleSuggestedAllowsOnce() async throws {
        let asked = try await HeldRequest.open()
        _ = await asked.harness.provider.perform(.decide(asked.id, .allowAlways))
        let reply = await asked.reply.value
        let verdict = try Verdict(reply)
        XCTAssertEqual(verdict.behavior, "allow")
        XCTAssertNil(verdict.decision["updatedPermissions"])
        await asked.harness.stop()
    }

    /// Decision 9.5: updatedPermissions holds the first suggestion of type addRules, as Claude Code sent it.
    func test_C6_allowAlwaysBuildsOnTheFirstRuleSuggestion() throws {
        let rule = #"{"behavior":"allow","destination":"localSettings","rules":[{"ruleContent":"touch:*","toolName":"Bash"}],"type":"addRules"}"#
        let body = try XCTUnwrap(PermissionReply.body(.allowAlways, suggestion: rule))
        let verdict = try Verdict(body)
        XCTAssertEqual(verdict.behavior, "allow")
        let updates = try XCTUnwrap(verdict.decision["updatedPermissions"] as? [[String: Any]])
        XCTAssertEqual(updates.count, 1)
        XCTAssertEqual(updates.first?["type"] as? String, "addRules")
        XCTAssertEqual(updates.first?["destination"] as? String, "localSettings")
        let other = try Verdict(XCTUnwrap(PermissionReply.body(.allowAlways, suggestion: #"{"type":"setMode","mode":"acceptEdits"}"#)))
        XCTAssertNil(other.decision["updatedPermissions"])
    }

    func test_C6_denyCarriesTheMessageAndStopSetsInterrupt() async throws {
        let asked = try await HeldRequest.open()
        let result = await asked.harness.provider.perform(.decide(asked.id, .deny(message: "Use the test script instead", stop: true)))
        let reply = await asked.reply.value
        let verdict = try Verdict(reply)
        XCTAssertEqual(result, .done)
        XCTAssertEqual(verdict.behavior, "deny")
        XCTAssertEqual(verdict.decision["message"] as? String, "Use the test script instead")
        XCTAssertEqual(verdict.decision["interrupt"] as? Bool, true)
        await asked.harness.stop()
    }

    func test_C6_denyWithNoMessageStillTellsClaudeWhy() throws {
        let verdict = try Verdict(XCTUnwrap(PermissionReply.body(.deny(message: nil, stop: false), suggestion: nil)))
        XCTAssertEqual(verdict.behavior, "deny")
        XCTAssertFalse((verdict.decision["message"] as? String ?? "").isEmpty)
        XCTAssertNil(verdict.decision["interrupt"])
    }

    func test_C6_passAnswers204WithNoDecision() async throws {
        let asked = try await HeldRequest.open()
        let result = await asked.harness.provider.perform(.decide(asked.id, .pass))
        let reply = await asked.reply.value
        XCTAssertEqual(result, .done)
        XCTAssertEqual(reply?.status, 204)
        XCTAssertEqual(reply?.body, Data())
        XCTAssertNil(PermissionReply.body(.pass, suggestion: nil))
        await asked.harness.stop()
    }

    /// The first answer wins. A later answer, or one after the terminal moved the session on, is refused.
    func test_C6_decideOnAClosedRequestIsRefused() async throws {
        let asked = try await HeldRequest.open()
        let first = await asked.harness.provider.perform(.decide(asked.id, .allow(confirmed: true)))
        XCTAssertEqual(first, .done)
        _ = await asked.reply.value
        let again = await asked.harness.provider.perform(.decide(asked.id, .deny(message: nil, stop: false)))
        guard case .refused = again else { return XCTFail("expected refused, got \(again)") }
        let unknown = await asked.harness.provider.perform(.decide(PermissionID("claude-code/permission/none"), .allow(confirmed: true)))
        guard case .refused = unknown else { return XCTFail("expected refused, got \(unknown)") }
        await asked.harness.stop()
    }

    /// M0 fact 2: the terminal answer wins. The next hook of the session passes the hold, so Halo's late answer is refused.
    func test_C6_terminalAnswerFirstRefusesTheLateDecision() async throws {
        let asked = try await HeldRequest.open()
        _ = try asked.harness.post(Fixture.hook("PostToolUse"))
        let reply = await asked.reply.value
        XCTAssertEqual(reply?.status, 204)
        let late = await asked.harness.provider.perform(.decide(asked.id, .allow(confirmed: true)))
        guard case .refused = late else { return XCTFail("expected refused, got \(late)") }
        await asked.harness.stop()
    }

    /// With no hook entries the provider holds no request, so it offers no decision.
    func test_C6_decideWithoutHooksIsUnsupported() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let result = await harness.provider.perform(.decide(PermissionID("claude-code/permission/toolu_x"), .allow(confirmed: true)))
        XCTAssertEqual(result, .unsupported)
        await harness.stop()
    }
}

/// A PermissionRequest the provider holds over real HTTP, paired with its PreToolUse.
struct HeldRequest {
    let harness: ProviderHarness
    let reply: Task<LocalHTTP.Reply?, Never>
    let id: PermissionID

    static func open() async throws -> HeldRequest {
        let harness = try ProviderHarness()
        try await harness.start()
        try await hook(harness)
        _ = try harness.post(Fixture.hook("PreToolUse"))
        let request = try Fixture.hook("PermissionRequest").edited(["session_id": DecideTests.lanternSession])
        let reply = harness.postHeld(request)
        try await harness.waitFor("blocked") { $0.contains { $0.kind.name == "blocked" } }
        let id = try XCTUnwrap(harness.events.lazy.compactMap(\.permissionID).first)
        return HeldRequest(harness: harness, reply: reply, id: id)
    }

    /// Applies the hooks step, so the link is hooked and the provider offers permissions.
    static func hook(_ harness: ProviderHarness) async throws {
        let steps = await harness.provider.setupSteps()
        try await harness.provider.apply(try XCTUnwrap(steps.first { $0.id == "hooks" }))
        try await harness.waitFor("hooked") { $0.last { $0.kind.name == "providerChanged" }?.kind == .providerChanged("hooked") }
    }
}

extension Event {
    var permissionID: PermissionID? {
        guard case .blocked(.permission(let request)) = kind else { return nil }
        return request.id
    }
}

/// The hookSpecificOutput of a reply.
struct Verdict {
    let event: String?
    let decision: [String: Any]

    var behavior: String? { decision["behavior"] as? String }

    init(_ reply: LocalHTTP.Reply?) throws {
        try self.init(XCTUnwrap(reply?.body))
    }

    init(_ body: Data) throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let output = try XCTUnwrap(object["hookSpecificOutput"] as? [String: Any])
        event = output["hookEventName"] as? String
        decision = try XCTUnwrap(output["decision"] as? [String: Any])
    }
}
