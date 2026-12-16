import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

final class TranscriptTests: XCTestCase {
    static let session = "5f2c0000-0000-4000-8000-000000000003"
    static let node = NodeID("claude-code/session/\(session)")

    /// One assistant line with usage. JSONSerialization picks the key order, so the scanner sees any order.
    static func assistant(_ index: Int, text: String = "done", session: String = session) throws -> Data {
        let usage: [String: Any] = ["input_tokens": 3, "output_tokens": index, "cache_read_input_tokens": 0, "cache_creation_input_tokens": 0]
        let message: [String: Any] = [
            "id": "msg_\(index)", "type": "message", "role": "assistant", "model": "claude-haiku-5-5",
            "content": [["type": "text", "text": text]], "usage": usage,
        ]
        let line: [String: Any] = [
            "parentUuid": NSNull(), "isSidechain": false, "type": "assistant", "uuid": "uuid-\(index)",
            "timestamp": String(format: "2026-12-16T18:%02d:%02d.000Z", index / 60 % 60, index % 60),
            "sessionId": session, "cwd": "/Users/dev/code/lantern", "message": message,
        ]
        return try JSONSerialization.data(withJSONObject: line) + Data([0x0A])
    }

    static func lines(_ range: ClosedRange<Int>) throws -> Data {
        try range.reduce(into: Data()) { $0 += try assistant($1) }
    }

    func tokenIDs(_ harness: ProviderHarness) -> [String] {
        harness.events.filter { $0.kind.name == "measured" && $0.id.raw.hasSuffix("measured.tokens") }.map(\.id.raw)
    }

    func test_C4_appendedLinesAreReadOnceFromTheStoredOffset() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let file = harness.transcript(Self.session)
        let fourth = try Self.assistant(4)
        try ProviderHarness.write(try Self.lines(1...3) + fourth.prefix(40), to: file)
        try await harness.waitFor("three messages") { _ in self.tokenIDs(harness).count == 3 }
        try ProviderHarness.append(fourth.dropFirst(40) + Self.lines(5...6), to: file)
        try await harness.waitFor("six messages") { _ in self.tokenIDs(harness).count >= 6 }
        try ProviderHarness.append(try Self.assistant(7), to: file)
        try await harness.waitFor("the seventh") { _ in self.tokenIDs(harness).count >= 7 }
        XCTAssertEqual(tokenIDs(harness), (1...7).map { "msg:msg_\($0)/measured.tokens" })
        XCTAssertEqual(Legality.storageProblems(in: harness.events), [])
        XCTAssertEqual(Legality.problems(in: harness.events), [])
        await harness.stop()
    }

    func test_C4_rewrittenFileIsReadAgainFromTheStart() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let file = harness.transcript(Self.session)
        try ProviderHarness.write(try Self.lines(1...2), to: file)
        try await harness.waitFor("two messages") { _ in self.tokenIDs(harness).count == 2 }
        let rewrite = file.deletingLastPathComponent().appending(path: "rewrite.tmp")
        try (try Self.assistant(90) + Self.lines(1...2)).write(to: rewrite)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: rewrite)
        try await harness.waitFor("the message at the new start") { _ in self.tokenIDs(harness).contains("msg:msg_90/measured.tokens") }
        await harness.stop()
    }

    /// A line longer than a 64 KB chunk, and one over 1 MB, keep their keys.
    func test_C4_longLinesAcrossChunksKeepTheirKeys() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let long = String(repeating: "lantern ", count: 25_000)
        let huge = String(repeating: "meridian ", count: 170_000)
        let content = try Self.assistant(1, text: long) + Self.assistant(2, text: huge) + Self.assistant(3)
        XCTAssertGreaterThan(content.count, 1_600_000)
        try ProviderHarness.write(content, to: harness.transcript(Self.session))
        try await harness.waitFor("three messages") { _ in self.tokenIDs(harness).count >= 3 }
        XCTAssertEqual(tokenIDs(harness), (1...3).map { "msg:msg_\($0)/measured.tokens" })
        let tokens = harness.events.compactMap { event -> TokenCount? in
            guard case .measured(.tokens(let count)) = event.kind else { return nil }
            return count
        }
        XCTAssertEqual(tokens.map(\.output), [1, 2, 3])
        await harness.stop()
    }

    func test_C4_transcriptsOutsideTheWindowAreNotIndexed() async throws {
        let now = Date(timeIntervalSince1970: 1_797_445_000)
        let old = "0a1d0000-0000-4000-8000-000000000004"
        var setup = ProviderHarness.Setup()
        setup.now = { now }
        let harness = try ProviderHarness(setup) { paths in
            let folder = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern")
            for (session, age) in [(Self.session, 1.0), (old, 40.0)] {
                let file = folder.appending(path: "\(session).jsonl")
                try ProviderHarness.write(try Self.lines(1...2), to: file)
                try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age * 86_400)], ofItemAtPath: file.path)
            }
        }
        try await harness.start()
        let subjects = Set(harness.events.map(\.subject.raw))
        XCTAssertTrue(subjects.contains(Self.node.raw))
        XCTAssertFalse(subjects.contains { $0.contains(old) })
        let items = try await harness.provider.transcript(NodeID("claude-code/session/\(old)"), Page())
        XCTAssertEqual(items.map(\.id), ["uuid-2", "uuid-1"])
        await harness.stop()
    }

    func test_C4_inspectorReadsNewestFirstAndPagesOlder() async throws {
        let harness = try ProviderHarness { paths in
            let file = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern/\(Self.session).jsonl")
            try ProviderHarness.write(try Self.lines(1...600), to: file)
        }
        try await harness.start()
        let all = try await harness.provider.transcript(Self.node, Page(limit: 1_000))
        XCTAssertEqual(all.map(\.id), (1...600).reversed().map { "uuid-\($0)" })
        var pages: [TranscriptItem] = []
        var before: String?
        for _ in 0..<3 {
            let page = try await harness.provider.transcript(Self.node, Page(before: before, limit: 250))
            pages += page
            before = page.last?.id
        }
        XCTAssertEqual(pages, all)
        await harness.stop()
    }

    func test_C4_peerAndToolRowsComeFromTheTranscript() async throws {
        let receiver = "31805965-0000-4000-8000-000000000001"
        let harness = try ProviderHarness { paths in
            let file = paths.projectsFolders[0].appending(path: "-Users-dev-code-meridian/\(receiver).jsonl")
            try ProviderHarness.write(Fixture.transcript("peer-message.jsonl"), to: file)
        }
        try await harness.start()
        let items = try await harness.provider.transcript(NodeID("claude-code/session/\(receiver)"), Page(limit: 500))
        XCTAssertTrue(items.contains { $0.role == .peer && $0.text == "hello from lantern, no reply needed" })
        XCTAssertEqual(items.map(\.at), items.map(\.at).sorted(by: >))
        await harness.stop()
    }

    /// Contract C-1 with decision 9.9: each title line is its own reading. The read that announces a
    /// session puts its names in the seed, so its own title lines add nothing.
    func test_C4_titleLinesBecomeTheirOwnReadings() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let fork = "7ec862f8-0da3-43b2-a350-4c136f0bfb66"
        let lines = try Fixture.transcript("fork-ai-title.jsonl").split(separator: 0x0A)
        let join = { (part: ArraySlice<Data>) in Data(part.joined(separator: [0x0A])) + Data([0x0A]) }
        try ProviderHarness.write(join(lines.prefix(62)), to: harness.transcript(fork))
        try await harness.waitFor("the session") { $0.contains { $0.subject.raw.hasSuffix(fork) } }
        try ProviderHarness.append(join(lines.dropFirst(62)), to: harness.transcript(fork))
        try await harness.waitFor("the new names") { $0.contains { $0.kind == .measured(.agentName("reply resumed word")) } }
        let names = harness.events.filter { $0.subject.raw.hasSuffix(fork) }.compactMap { event -> Reading? in
            guard case .measured(let reading) = event.kind, Self.readingName(reading) != "other" else { return nil }
            return reading
        }
        XCTAssertEqual(names, [.title("reply resumed word"), .agentName("reply resumed word")])
        guard case .appeared(let seed)? = harness.events.first(where: { $0.subject.raw.hasSuffix(fork) })?.kind else { return XCTFail("no seed") }
        XCTAssertEqual(seed.hints.chosen, "lab-bg-lantern")
        XCTAssertEqual(seed.hints.agent, "lab-bg-lantern")
        XCTAssertNil(seed.hints.title)
        await harness.stop()
    }

    static func readingName(_ reading: Reading) -> String {
        switch reading {
        case .name: "name"
        case .agentName: "agentName"
        case .title: "title"
        default: "other"
        }
    }

    func test_C4_subagentTranscriptResolvesUnderItsSession() async throws {
        let lantern = "34ad9b6b-5874-4e57-9661-f3773dbdfe8e"
        let agent = "a19836570621268e9"
        let harness = try ProviderHarness { paths in
            let folder = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern")
            try ProviderHarness.write(Fixture.transcript("subagents.jsonl"), to: folder.appending(path: "\(lantern).jsonl"))
            let file = folder.appending(path: "\(lantern)/subagents/agent-\(agent).jsonl")
            try ProviderHarness.write(Fixture.transcript("subagents/agent-\(agent).jsonl"), to: file)
        }
        try await harness.start()
        _ = try harness.post(Fixture.hook("SubagentStart"))
        try await harness.waitFor("the subagent") { $0.contains { $0.subject.raw.hasSuffix(agent) } }
        let items = try await harness.provider.transcript(NodeID("claude-code/subagent/\(agent)"), Page(limit: 100))
        XCTAssertTrue(items.contains { $0.role == .tool && $0.tool?.summary == "echo from-subagent" })
        XCTAssertTrue(items.contains { $0.role == .user })
        await harness.stop()
    }

    func test_C4_storedOffsetsSurviveARestart() async throws {
        var setup = ProviderHarness.Setup()
        setup.offsets = true
        let first = try ProviderHarness(setup) { paths in
            let file = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern/\(Self.session).jsonl")
            try ProviderHarness.write(try Self.lines(1...5), to: file)
        }
        try await first.start()
        XCTAssertEqual(tokenIDs(first).count, 5)
        await first.stop()
        setup.folder = first.folder
        let second = try ProviderHarness(setup)
        try await second.start()
        XCTAssertEqual(tokenIDs(second), [])
        try ProviderHarness.append(try Self.assistant(6), to: second.transcript(Self.session))
        try await second.waitFor("the new message") { _ in self.tokenIDs(second).count == 1 }
        XCTAssertEqual(tokenIDs(second), ["msg:msg_6/measured.tokens"])
        await second.stop()
    }
}
