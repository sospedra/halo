import Foundation
import HaloClaudeCode
import HaloKit
import os
import XCTest

final class SetupTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_797_445_000)

    static let events = [
        "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionDenied",
        "Notification", "Stop", "StopFailure", "Interrupt", "SubagentStart", "SubagentStop", "TeammateIdle",
        "TaskCreated", "TaskCompleted", "PreCompact", "PostCompact", "CwdChanged",
    ]

    static let personal = Data(#"{"model":"opus","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"guard.sh"}]}]}}"#.utf8)

    func settings(_ harness: ProviderHarness) throws -> [String: Any] {
        let data = try Data(contentsOf: harness.paths.settingsFile)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func entries(_ settings: [String: Any], _ event: String) -> [[String: Any]] {
        let groups = (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
    }

    func test_C1_hooksStepAddsEveryEntryAndKeepsTheRest() async throws {
        var setup = ProviderHarness.Setup()
        setup.port = 47811
        let harness = try ProviderHarness(setup) { paths in
            try ProviderHarness.write(Self.personal, to: paths.settingsFile)
        }
        let steps = await harness.provider.setupSteps()
        XCTAssertEqual(steps.map(\.id), ["hooks", "statusLine"])
        XCTAssertTrue(try XCTUnwrap(steps.first).change.contains("/h/\(harness.token)"))
        try await harness.provider.apply(try XCTUnwrap(steps.first))
        let written = try settings(harness)
        XCTAssertEqual(written["model"] as? String, "opus")
        let url = "\"http://127.0.0.1:47811/h/\(harness.token)\""
        for event in Self.events {
            let halo = entries(written, event).filter { ($0["command"] as? String)?.contains(url) == true }
            XCTAssertEqual(halo.count, 1, event)
            XCTAssertEqual(halo.first?["type"] as? String, "command", event)
            XCTAssertEqual(halo.first?["timeout"] as? Int, 7, event)
            XCTAssertNil(halo.first?["url"], event)
        }
        let ask = entries(written, "PermissionRequest")
        XCTAssertEqual(ask.count, 1)
        XCTAssertEqual(ask.first?["timeout"] as? Int, 605)
        XCTAssertTrue((ask.first?["command"] as? String ?? "").contains(url))
        let start = entries(written, "SessionStart")
        XCTAssertEqual(start.count, 1)
        XCTAssertEqual(start.first?["type"] as? String, "command")
        XCTAssertEqual(start.first?["async"] as? Bool, true)
        XCTAssertTrue((start.first?["command"] as? String ?? "").contains("/s/\(harness.token)?pid=$PPID"))
        let all = (Self.events + ["PermissionRequest", "SessionStart"]).flatMap { entries(written, $0) }
        XCTAssertFalse(all.contains { $0["onFailure"] != nil })
        XCTAssertTrue(entries(written, "PreToolUse").contains { $0["command"] as? String == "guard.sh" })
        let after = await harness.provider.setupSteps()
        XCTAssertEqual(after.map(\.id), ["statusLine"])
    }

    func test_C1_revertedHooksStepRemovesOnlyHalosEntries() async throws {
        var setup = ProviderHarness.Setup()
        setup.port = 47811
        let harness = try ProviderHarness(setup) { paths in
            try ProviderHarness.write(Self.personal, to: paths.settingsFile)
        }
        let listed = await harness.provider.setupSteps()
        let step = try XCTUnwrap(listed.first)
        try await harness.provider.apply(step)
        try await harness.provider.apply(step)
        XCTAssertEqual(entries(try settings(harness), "Stop").count, 1)
        try await harness.provider.apply(step.reverted)
        let reverted = try settings(harness)
        XCTAssertEqual(reverted["model"] as? String, "opus")
        let hooks = try XCTUnwrap(reverted["hooks"] as? [String: Any])
        XCTAssertEqual(Array(hooks.keys), ["PreToolUse"])
        XCTAssertEqual(entries(reverted, "PreToolUse").map { $0["command"] as? String }, ["guard.sh"])
        let steps = await harness.provider.setupSteps()
        XCTAssertEqual(steps.map(\.id), ["hooks", "statusLine"])
    }

    func test_C1_hooksStepRemovesTheEntriesOfARetiredToken() async throws {
        let old = "fedcba9876543210fedcba9876543210"
        var before = ProviderHarness.Setup()
        before.port = 47811
        let first = try ProviderHarness(before)
        let steps = await first.provider.setupSteps()
        try await first.provider.apply(try XCTUnwrap(steps.first))
        let written = try Data(contentsOf: first.paths.settingsFile)
        let stale = Data(String(decoding: written, as: UTF8.self).replacingOccurrences(of: first.token, with: old).utf8)

        var after = ProviderHarness.Setup()
        after.port = 47811
        after.retired = [old]
        let renewed = try ProviderHarness(after) { paths in try ProviderHarness.write(stale, to: paths.settingsFile) }
        let listed = await renewed.provider.setupSteps()
        try await renewed.provider.apply(try XCTUnwrap(listed.first))
        let text = String(decoding: try Data(contentsOf: renewed.paths.settingsFile), as: UTF8.self)
        XCTAssertFalse(text.contains(old), "no entry of the old token is left")
        XCTAssertEqual(entries(try settings(renewed), "Stop").count, 1)
    }

    /// The settings of a person who also runs another tool on the port Halo had before.
    static let shared = Data(#"""
    {"model":"opus","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"guard.sh"}]}],
    "Stop":[{"hooks":[{"type":"http","url":"http://127.0.0.1:47600/h/another-tool","timeout":5}]}]}}
    """#.utf8)

    /// A person who ran an older build has Halo's entries on the port of that build. At launch Halo moves its own
    /// entries to the port it listens on now. Every other byte of the file stays, and the hooks step stays applied.
    func test_hooksOnTheOldPortMoveToTheNewPort() async throws {
        for (former, dev) in [(UInt16(47600), false), (UInt16(47601), true)] {
            var before = ProviderHarness.Setup()
            before.port = former
            let older = try ProviderHarness(before) { paths in try ProviderHarness.write(Self.shared, to: paths.settingsFile) }
            older.keepFolder = true
            let listed = await older.provider.setupSteps()
            try await older.provider.apply(try XCTUnwrap(listed.first { $0.id == "hooks" }))
            let applied = String(decoding: try Data(contentsOf: older.paths.settingsFile), as: UTF8.self)
            let config = older.folder.appending(path: "data/config.json")
            try HookConfig(port: former, token: older.token).save(to: config)

            let port = HookConfig.load(from: config, dev: dev, user: 501).config.port
            var after = ProviderHarness.Setup()
            after.port = port
            after.folder = older.folder
            let newer = try ProviderHarness(after)
            newer.begin()

            XCTAssertFalse(HookConfig.formerPorts.contains(port), "Halo listens on \(port)")
            let moved = String(decoding: try Data(contentsOf: newer.paths.settingsFile), as: UTF8.self)
            let expected = applied
                .replacingOccurrences(of: ":\(former)/h/\(older.token)", with: ":\(port)/h/\(older.token)")
                .replacingOccurrences(of: ":\(former)/s/\(older.token)", with: ":\(port)/s/\(older.token)")
            XCTAssertEqual(moved, expected, "only the port of Halo's own entries changed")
            XCTAssertTrue(moved.contains("http://127.0.0.1:47600/h/another-tool"), "the other tool keeps its port")
            XCTAssertEqual(entries(try settings(newer), "Stop").filter { ($0["command"] as? String)?.contains(":\(port)/h/") == true }.count, 1)
            let steps = await newer.provider.setupSteps()
            XCTAssertFalse(steps.contains { $0.id == "hooks" }, "the hooks step stays applied")
            await newer.stop()
        }
    }

    /// The settings of a person who ran a build that wrote HTTP hooks, and who also runs another tool with one.
    static func older(token: String) -> Data {
        Data(#"""
        {"model":"opus","hooks":{
        "PermissionRequest":[{"hooks":[{"type":"http","url":"http://127.0.0.1:47601/h/TOKEN","timeout":600}]}],
        "SessionStart":[{"hooks":[{"type":"command","async":true,"command":"curl -s -m 1 --data-binary @- \"http://127.0.0.1:47601/s/TOKEN?pid=$PPID\" || true"}]}],
        "Stop":[{"hooks":[{"type":"http","url":"http://127.0.0.1:47600/h/another-tool","timeout":5},
        {"type":"http","url":"http://127.0.0.1:47601/h/TOKEN","timeout":2}]}]}}
        """#.replacingOccurrences(of: "TOKEN", with: token).utf8)
    }

    /// An older build wrote Halo's entries as HTTP hooks, and Claude Code reports each one as failed while Halo is
    /// closed. At launch Halo writes its own entries again as commands. The HTTP hook of another tool stays.
    func test_httpHooksOfAnOlderBuildBecomeCommands() async throws {
        var setup = ProviderHarness.Setup()
        setup.port = 48211
        let harness = try ProviderHarness(setup) { paths in
            try ProviderHarness.write(Self.older(token: "0123456789abcdef0123456789abcdef"), to: paths.settingsFile)
        }
        harness.begin()

        let written = try settings(harness)
        let text = String(decoding: try Data(contentsOf: harness.paths.settingsFile), as: UTF8.self)
        XCTAssertFalse(text.contains(":47601/"), "no entry of Halo names the old port")
        let stop = entries(written, "Stop")
        XCTAssertEqual(stop.map { $0["type"] as? String }, ["http", "command"])
        XCTAssertEqual(stop.first?["url"] as? String, "http://127.0.0.1:47600/h/another-tool")
        XCTAssertEqual(stop.first?["timeout"] as? Int, 5)
        for event in ["Stop", "PermissionRequest", "SessionStart"] {
            let own = entries(written, event).filter { ($0["command"] as? String)?.contains(harness.token) == true }
            XCTAssertEqual(own.count, 1, event)
            XCTAssertTrue((own.first?["command"] as? String ?? "").contains("http://127.0.0.1:48211/"), event)
            XCTAssertTrue((own.first?["command"] as? String ?? "").hasSuffix("|| true"), event)
        }
        XCTAssertEqual(written["model"] as? String, "opus")
        await harness.stop()
    }

    /// What Claude Code does with a command hook: a shell runs the command with the hook's JSON on standard input.
    private static func run(_ command: String, input: Data) throws -> (status: Int32, output: Data, errors: Data) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        let (stdin, stdout, stderr) = (Pipe(), Pipe(), Pipe())
        (process.standardInput, process.standardOutput, process.standardError) = (stdin, stdout, stderr)
        try process.run()
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        let output = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let errors = try stderr.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return (process.terminationStatus, output, errors)
    }

    private func command(_ harness: ProviderHarness, _ event: String) throws -> String {
        let own = entries(try settings(harness), event).compactMap { $0["command"] as? String }
        return try XCTUnwrap(own.first { $0.contains(harness.token) }, event)
    }

    /// Halo is closed: nothing listens on the port of its entries. Each hook command ends with success and prints
    /// nothing, so Claude Code reports no failed hook and adds nothing to the session.
    func test_hookCommandsSucceedWhileHaloIsClosed() async throws {
        var setup = ProviderHarness.Setup()
        setup.port = 1
        let harness = try ProviderHarness(setup)
        let listed = await harness.provider.setupSteps()
        try await harness.provider.apply(try XCTUnwrap(listed.first { $0.id == "hooks" }))
        for event in ["UserPromptSubmit", "Stop", "PermissionRequest", "SessionStart"] {
            let result = try Self.run(try command(harness, event), input: try Fixture.hook(event))
            XCTAssertEqual(result.status, 0, event)
            XCTAssertEqual(result.output, Data(), event)
            XCTAssertEqual(result.errors, Data(), event)
        }
    }

    /// Halo runs: the command of an event delivers the hook and prints nothing. The command of a PermissionRequest
    /// waits for the decision and prints it, as Claude Code reads it. A hook of 2 MB arrives within the limit.
    func test_hookCommandsDeliverToHaloAndPrintItsDecision() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        try await HeldRequest.hook(harness)
        let large = try Fixture.hook("PreToolUse").edited(["padding": String(repeating: "x", count: 2_000_000)])
        let start = ContinuousClock.now
        let sent = try Self.run(try command(harness, "PreToolUse"), input: large)
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(900), "curl does not wait for a 100 Continue")
        XCTAssertEqual(sent.status, 0)
        XCTAssertEqual(sent.output, Data())
        try await harness.waitFor("the tool call") { $0.contains { $0.kind.name == "toolStarted" } }

        let ask = try command(harness, "PermissionRequest")
        let request = try Fixture.hook("PermissionRequest").edited(["session_id": DecideTests.lanternSession])
        let held = Task.detached { try Self.run(ask, input: request) }
        try await harness.waitFor("blocked") { $0.contains { $0.kind.name == "blocked" } }
        let id = try XCTUnwrap(harness.events.lazy.compactMap(\.permissionID).first)
        let result = await harness.provider.perform(.decide(id, .allow(confirmed: true)))
        XCTAssertEqual(result, .done)
        let answered = try await held.value
        XCTAssertEqual(answered.status, 0)
        XCTAssertEqual(try Verdict(answered.output).behavior, "allow")
        await harness.stop()
    }

    /// A person who turned the hooks step off has no entry of Halo. The launch on a new port writes nothing.
    func test_hooksStepThatIsOffStaysOffWhenThePortMoves() async throws {
        var setup = ProviderHarness.Setup()
        setup.port = HookConfig.port
        let harness = try ProviderHarness(setup) { paths in try ProviderHarness.write(Self.shared, to: paths.settingsFile) }
        harness.begin()

        XCTAssertEqual(try Data(contentsOf: harness.paths.settingsFile), Self.shared)
        let steps = await harness.provider.setupSteps()
        XCTAssertTrue(steps.contains { $0.id == "hooks" }, "the step is still missing")
        await harness.stop()
    }

    func test_C1_linkStateFollowsTheHooksThePolicyAndTheServer() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let links: () -> [StatePath] = { harness.events.compactMap { event -> StatePath? in
            guard case .providerChanged(let link) = event.kind else { return nil }
            return link
        } }
        XCTAssertEqual(links(), ["hookless"])
        XCTAssertEqual(harness.provider.capabilities, [.start, .resume, .subagents, .cost])
        let missing = await harness.provider.setupSteps()
        try await harness.provider.apply(try XCTUnwrap(missing.first))
        try await harness.waitFor("hooked") { _ in links().last == "hooked" }
        XCTAssertFalse(harness.provider.capabilities.contains(.interrupt))
        XCTAssertTrue(harness.provider.capabilities.isSuperset(of: [.permissions, .chat, .tasks, .notifications]))
        let checks = await harness.provider.health()
        XCTAssertEqual(checks.map(\.name), ["claude", "hooks", "hook policy", "hook server", "recent hook"])
        XCTAssertEqual(checks.map(\.passed), [true, true, true, true, true])
        try ProviderHarness.write(Self.personal, to: harness.paths.settingsFile)
        try await harness.waitFor("hookless again") { _ in links().last == "hookless" }
        try ProviderHarness.write(Data(#"{"allowManagedHooksOnly": true}"#.utf8), to: harness.paths.managedSettingsFile)
        let again = await harness.provider.setupSteps()
        try await harness.provider.apply(try XCTUnwrap(again.first))
        let blocked = await harness.provider.health()
        XCTAssertEqual(blocked.first { $0.name == "hook policy" }?.passed, false)
        XCTAssertEqual(harness.provider.capabilities, [.start, .resume, .subagents, .cost])
        await harness.stop()
    }

    /// § Doctor checks: the recent hook check fails when a live session writes to its transcript and no hook comes.
    func test_C1_recentHookCheckComparesHooksWithTranscriptActivity() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let quiet = await harness.provider.health()
        XCTAssertEqual(quiet.first { $0.name == "recent hook" }?.passed, true)
        let session = "5f2c0000-0000-4000-8000-0000000000d1"
        let line = #"{"type":"user","uuid":"u1","timestamp":"\#(ISO8601DateFormatter().string(from: Date()))","message":{"role":"user","content":"hi"}}"#
        try ProviderHarness.write(Data((line + "\n").utf8), to: harness.transcript(session))
        try await harness.waitFor("the session") { $0.contains { $0.subject.raw.hasSuffix(session) } }
        let silent = await harness.provider.health()
        XCTAssertEqual(silent.first { $0.name == "recent hook" }?.passed, false)
        XCTAssertEqual(try harness.post(Fixture.hook("Stop")).status, 204)
        try await harness.waitFor("the hook") { $0.contains { $0.kind.name == "turnEnded" } }
        let heard = await harness.provider.health()
        XCTAssertEqual(heard.first { $0.name == "recent hook" }?.passed, true)
        await harness.stop()
    }

    /// § Doctor checks: the age of the last hook reads in s, then min, then h, then d, as the usage capsule does.
    func test_doctorShowsTheHookAgeInLargerUnits() async throws {
        let start = start
        let clock = OSAllocatedUnfairLock(initialState: start)
        var setup = ProviderHarness.Setup()
        setup.now = { clock.withLock { $0 } }
        let harness = try ProviderHarness(setup)
        try await harness.start()
        XCTAssertEqual(try harness.post(Fixture.hook("Stop")).status, 204)
        try await harness.waitFor("the hook") { $0.contains { $0.kind.name == "turnEnded" } }

        let ages: [(TimeInterval, String)] = [
            (45, "45 s"), (59, "59 s"), (60, "1 min"), (5 * 60 + 20, "5 min"), (59 * 60 + 59, "59 min"),
            (3_600, "1 h"), (5 * 3_600 + 1_800, "5 h"), (47 * 3_600, "47 h"), (48 * 3_600, "2 d"), (9 * 86_400, "9 d"),
        ]
        for (seconds, age) in ages {
            clock.withLock { $0 = start.addingTimeInterval(seconds) }
            let checks = await harness.provider.health()
            XCTAssertEqual(checks.first { $0.name == "recent hook" }?.detail, "the last hook arrived \(age) ago")
        }
        await harness.stop()
    }

    func test_C1_noClaudeCodeMeansAbsent() async throws {
        var setup = ProviderHarness.Setup()
        setup.claudeFolder = false
        let harness = try ProviderHarness(setup)
        try await harness.start()
        XCTAssertTrue(harness.events.contains { $0.kind == .providerChanged("absent") })
        XCTAssertEqual(harness.provider.capabilities, [])
        await harness.stop()
    }

    /// Decision 9.5: PermissionRequest carries no tool_use_id. It pairs with the newest open call of the same agent.
    func test_C1_permissionPairsWithTheNewestOpenCallOfItsAgent() throws {
        var mapper = HookMapper()
        let session = "34ad9b6b-5874-4e57-9661-f3773dbdfe8e"
        let input: [String: Any] = ["command": "touch perm-probe.txt && echo made", "description": "Create perm-probe.txt and print confirmation"]
        _ = mapper.map(try Fixture.hook("PreToolUse").edited(["tool_input": input, "tool_use_id": "toolu_older"]), at: start)
        _ = mapper.map(try Fixture.hook("PreToolUse").edited(["tool_input": input, "tool_use_id": "toolu_newer"]), at: start)
        let rules: [[String: Any]] = [
            ["type": "addDirectories", "directories": ["/Users/dev/code/lantern"], "destination": "session"],
            ["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": "touch:*"]], "behavior": "allow", "destination": "localSettings"],
        ]
        let request = try Fixture.hook("PermissionRequest").edited(["session_id": session, "permission_suggestions": rules])
        let blocked = mapper.map(request, at: start).compactMap { event -> PermissionRequest? in
            guard case .blocked(.permission(let request)) = event.kind else { return nil }
            return request
        }
        XCTAssertEqual(blocked.map(\.call.id), [ToolCallID("toolu_newer")])
        XCTAssertEqual(blocked.first?.id, PermissionID("claude-code/permission/toolu_newer"))
        let suggestion = try XCTUnwrap(blocked.first?.suggestion)
        XCTAssertTrue(suggestion.contains("addRules"))
        XCTAssertFalse(suggestion.contains("addDirectories"))
    }

    /// Decision 9.4 keys a block by session and agent: the session's own hooks leave a subagent's request held.
    func test_C1_subagentPermissionWaitsForThatSubagent() throws {
        var mapper = HookMapper()
        _ = mapper.map(try Fixture.hook("SubagentStart"), at: start)
        _ = mapper.map(try Fixture.hook("PreToolUse-subagent-Bash"), at: start)
        let request = try Fixture.hook("PermissionRequest").edited([
            "session_id": "34ad9b6b-5874-4e57-9661-f3773dbdfe8e", "agent_id": "a19836570621268e9",
            "tool_input": ["command": "echo from-subagent", "description": "Echo from-subagent text"],
        ])
        let blocked = mapper.map(request, at: start)
        XCTAssertEqual(blocked.last?.subject, NodeID("claude-code/subagent/a19836570621268e9"))
        XCTAssertEqual(blocked.last?.kind.name, "blocked")
        let main = mapper.map(try Fixture.hook("PreToolUse"), at: start)
        XCTAssertFalse(main.contains { $0.kind == .unblocked })
        let own = mapper.map(try Fixture.hook("PreToolUse-subagent-Bash").edited(["tool_use_id": "toolu_next"]), at: start)
        XCTAssertEqual(own.first?.kind, .unblocked)
        XCTAssertEqual(own.first?.subject, NodeID("claude-code/subagent/a19836570621268e9"))
    }

    /// Decision 9.11: a subagent's result is a turn of the session, not a person's prompt.
    func test_C1_subagentResultStartsATurnWithoutAPromptHash() throws {
        var mapper = HookMapper()
        _ = mapper.map(try Fixture.hook("SubagentStart"), at: start)
        let result = mapper.map(try Fixture.hook("UserPromptSubmit-task-notification"), at: start)
        guard case .turnStarted(let turn)? = result.last?.kind else { return XCTFail("no turn") }
        XCTAssertEqual(turn.summary, "Agent \"Run echo subagent probe\" finished")
        XCTAssertNil(turn.hash)
        XCTAssertEqual(turn.from, NodeID("claude-code/subagent/a19836570621268e9"))
    }
}
