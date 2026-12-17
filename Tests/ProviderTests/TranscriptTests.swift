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

    /// Decision 9.20: the first scan streams, newest first. A FIFO stands in for a slow older transcript:
    /// the scan waits on it until the test writes, and by then the newest session has appeared.
    func test_firstScanStreamsNewestSessionFirst() async throws {
        let sessions = ["newest": "aaaa0000-0000-4000-8000-0000000000f1", "slow": "bbbb0000-0000-4000-8000-0000000000f2",
                        "oldest": "cccc0000-0000-4000-8000-0000000000f3"]
        let node = { (name: String) in NodeID("claude-code/session/\(sessions[name] ?? "")") }
        let now = Date()
        var fifo = URL(filePath: "/")
        let harness = try ProviderHarness { paths in
            let folder = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern")
            let file = { (name: String) in folder.appending(path: "\(sessions[name] ?? "").jsonl") }
            try ProviderHarness.write(try Self.assistant(1, session: sessions["newest"] ?? ""), to: file("newest"))
            try ProviderHarness.write(try Self.assistant(2, session: sessions["oldest"] ?? ""), to: file("oldest"))
            fifo = file("slow")
            XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
            for (name, age) in [("newest", 0.0), ("slow", 3_600.0), ("oldest", 7_200.0)] {
                try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: file(name).path)
            }
        }
        harness.begin()
        try await harness.waitFor("the newest session") { $0.contains { $0.subject == node("newest") && $0.kind.name == "appeared" } }
        XCTAssertFalse(harness.events.contains { $0.kind == .lifecycle(.caughtUp) })
        XCTAssertFalse(harness.events.contains { $0.subject == node("oldest") })
        try await Self.release(fifo)
        try await harness.waitFor("the first scan") { $0.contains { $0.kind == .lifecycle(.caughtUp) } }
        let newest = try XCTUnwrap(harness.events.firstIndex { $0.subject == node("newest") })
        let oldest = try XCTUnwrap(harness.events.firstIndex { $0.subject == node("oldest") })
        let done = try XCTUnwrap(harness.events.firstIndex { $0.kind == .lifecycle(.caughtUp) })
        XCTAssertLessThan(newest, oldest)
        XCTAssertLessThan(oldest, done)
        await harness.stop()
    }

    /// One line of a long session: a prompt, a reply, a thinking block, or a tool call with its large result.
    static func line(_ type: String, _ uuid: String, second: Int, content: Any) throws -> Data {
        let line: [String: Any] = [
            "isSidechain": false, "type": type, "uuid": uuid, "sessionId": session, "cwd": "/Users/dev/code/lantern",
            "timestamp": String(format: "2026-12-16T%02d:%02d:%02d.000Z", second / 3_600, second / 60 % 60, second % 60),
            "message": ["role": type, "content": content],
        ]
        return try JSONSerialization.data(withJSONObject: line) + Data([0x0A])
    }

    /// A turn of a long session: the prompt, ten steps of thinking, a tool call and a 16 KB result, then the reply.
    static func longTurn(_ turn: Int) throws -> Data {
        let output = String(repeating: "let gauge = ring.width(42)\n", count: 700)
        var lines = try line("user", "turn-\(turn)-prompt", second: turn * 60, content: "prompt \(turn)")
        for step in 0..<10 {
            let id = "turn-\(turn)-step-\(step)"
            let second = turn * 60 + step * 3
            lines += try line("assistant", id + "-thinking", second: second + 1, content: [["type": "thinking", "thinking": "", "signature": "c2lnbg"]])
            lines += try line("assistant", id + "-call", second: second + 2, content: [["type": "tool_use", "id": id, "name": "Read", "input": ["file_path": "/Users/dev/code/lantern/Ring.swift"]]])
            lines += try line("user", id + "-result", second: second + 3, content: [["type": "tool_result", "tool_use_id": id, "content": output]])
        }
        return try lines + line("assistant", "turn-\(turn)-reply", second: turn * 60 + 40, content: [["type": "text", "text": "reply \(turn)"]])
    }

    func test_largeTranscriptOpensFromItsEnd() async throws {
        let turns = 120
        var size = 0
        let harness = try ProviderHarness { paths in
            let file = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern/\(Self.session).jsonl")
            try ProviderHarness.write(Data(), to: file)
            for turn in 0..<turns {
                let lines = try Self.longTurn(turn)
                try ProviderHarness.append(lines, to: file)
                size += lines.count
            }
        }
        XCTAssertGreaterThan(size, 20 * 1_048_576)
        let chunk: UInt64 = 256 * 1_024

        let newest = try await harness.provider.transcript(Self.node, Page())
        XCTAssertEqual(newest.count, 50)
        XCTAssertEqual(newest.first?.text, "reply \(turns - 1)")
        XCTAssertEqual(newest.map(\.at), newest.map(\.at).sorted(by: >))
        let firstRead = harness.provider.transcriptBytesRead
        XCTAssertGreaterThan(firstRead, 0)
        XCTAssertLessThan(firstRead, UInt64(size) / 20, "the newest page reads the end of the file, never the whole file")

        var rows = newest
        for _ in 0..<4 {
            rows += try await harness.provider.transcript(Self.node, Page(before: rows.last?.id))
        }
        XCTAssertEqual(rows.count, 250)
        XCTAssertEqual(Set(rows.map(\.id)).count, 250, "no row comes twice")
        XCTAssertEqual(rows.map(\.at), rows.map(\.at).sorted(by: >))
        let olderRead = harness.provider.transcriptBytesRead - firstRead
        XCTAssertLessThanOrEqual(olderRead, 4 * (firstRead + chunk), "an older page reads on from the page before it")

        let whole = try await harness.provider.transcript(Self.node, Page(limit: 10_000))
        XCTAssertEqual(Array(whole.prefix(250)), rows)
        XCTAssertEqual(whole.last?.text, "prompt 0")
    }

    func test_thinkingBlocksAreStepRowsOfTheTranscript() async throws {
        let harness = try ProviderHarness { paths in
            let file = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern/\(Self.session).jsonl")
            try ProviderHarness.write(try Self.longTurn(0), to: file)
        }
        let rows = try await harness.provider.transcript(Self.node, Page(limit: 100))
        XCTAssertEqual(rows.count, 22)
        XCTAssertEqual(rows.filter { $0.role == .user }.map(\.text), ["prompt 0"])
        XCTAssertEqual(rows.filter { $0.role == .assistant }.map(\.text), ["reply 0"])
        XCTAssertEqual(rows.filter { $0.role == .tool }.filter { $0.tool != nil }.count, 10)
        XCTAssertEqual(rows.filter { $0.role == .thinking }.map(\.text), Array(repeating: "Thinking", count: 10))
        XCTAssertEqual(rows.filter { $0.role == .tool && $0.tool == nil }.count, 0, "thinking has its own role")

        let timed = "31805965-0000-4000-8000-000000000002"
        try ProviderHarness.write(Fixture.transcript("peer-message.jsonl"), to: harness.transcript(timed, project: "-Users-dev-code-meridian"))
        let recorded = try await harness.provider.transcript(NodeID("claude-code/session/\(timed)"), Page(limit: 500))
        XCTAssertTrue(recorded.contains { $0.role == .thinking && $0.tool == nil && $0.text == "Thought for 0.5 s" })
    }

    /// The rows Claude Code writes for itself in a session that ran /compact: the caveat of a local command,
    /// the slash command, its output and the summary of the compaction. None is a message of the person.
    func test_metaRowsAreSteps() async throws {
        let lantern = "34ad9b6b-5874-4e57-9661-f3773dbdfe8e"
        let harness = try ProviderHarness { paths in
            let folder = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern")
            try ProviderHarness.write(Fixture.transcript("subagents.jsonl"), to: folder.appending(path: "\(lantern).jsonl"))
        }
        let rows = try await harness.provider.transcript(NodeID("claude-code/session/\(lantern)"), Page(limit: 1_000))
        let person = rows.filter { $0.role == .user }
        XCTAssertEqual(person.count, 1, "the one prompt the person sent: \(person.map { $0.text.prefix(40) })")
        XCTAssertTrue(person[0].text.hasPrefix("Do these steps exactly"))

        let notes = rows.filter { $0.role == .tool && $0.tool == nil }.sorted { $0.at < $1.at }.map(\.text)
        XCTAssertEqual(notes.count, 4, "\(notes)")
        XCTAssertTrue(notes.contains("/compact"), "the slash command reads as the person typed it: \(notes)")
        XCTAssertTrue(notes.contains { $0.hasPrefix("Compacted") }, "the output of the command, without its tags: \(notes)")
        XCTAssertTrue(notes.contains { $0.hasPrefix("The command below was run directly in Claude Code") }, "\(notes)")
        XCTAssertTrue(notes.contains { $0.hasPrefix("This session is being continued") }, "the summary of the compaction: \(notes)")
        XCTAssertFalse(rows.contains { $0.text.contains("<command-name>") || $0.text.contains("<local-command") }, "no tag shows")
    }

    /// A slash command with arguments, a failed local command, and a meta row with text blocks.
    func test_commandRowsReadAsThePersonTypedThem() async throws {
        func line(_ id: Int, _ content: Any, meta: Bool = false) throws -> Data {
            var row: [String: Any] = [
                "type": "user", "uuid": "00000000-0000-4000-8000-00000000000\(id)", "isSidechain": false,
                "timestamp": "2026-12-16T18:00:0\(id).000Z", "message": ["role": "user", "content": content],
            ]
            if meta { row["isMeta"] = true }
            return try JSONSerialization.data(withJSONObject: row) + Data("\n".utf8)
        }
        let command = "<command-name>/model</command-name>\n<command-message>model</command-message>\n<command-args>opus</command-args>"
        let content = try line(1, "fix the ring")
            + line(2, command)
            + line(3, "<local-command-stderr>Unknown model</local-command-stderr>")
            + line(4, [["type": "text", "text": "Caveat for the agent"]], meta: true)
            + line(5, [["type": "text", "text": "and the tests"]])
        let harness = try ProviderHarness { paths in
            try ProviderHarness.write(content, to: paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern/\(Self.session).jsonl"))
        }
        let rows = try await harness.provider.transcript(Self.node, Page(limit: 100))
        XCTAssertEqual(rows.reversed().map(\.text), ["fix the ring", "/model opus", "Unknown model", "Caveat for the agent", "and the tests"])
        XCTAssertEqual(rows.reversed().map(\.role), [.user, .tool, .tool, .tool, .user])
        XCTAssertTrue(rows.allSatisfy { $0.tool == nil })
    }

    /// A FIFO stands in for a slow disk: the read waits in `open` until a writer comes. The test goes on
    /// on the main actor meanwhile, which it could not do if the read held the main thread. If the read did
    /// hold it, the rescue thread writes after 5 s, so the test fails and does not hang.
    @MainActor func test_transcriptReadLeavesTheMainThreadFree() async throws {
        var fifo = URL(filePath: "/")
        let harness = try ProviderHarness { paths in
            fifo = paths.projectsFolders[0].appending(path: "-Users-dev-code-lantern/\(Self.session).jsonl")
            try FileManager.default.createDirectory(at: fifo.deletingLastPathComponent(), withIntermediateDirectories: true)
            XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        }
        let provider = harness.provider
        let rescued = Locked(false)
        let path = fifo.path
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 5)
            let descriptor = open(path, O_WRONLY | O_NONBLOCK)
            guard descriptor >= 0 else { return }
            rescued.set(true)
            close(descriptor)
        }
        let reading = Task { @MainActor in try await provider.transcript(Self.node, Page()) }
        var turns = 0
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(20))
            MainActor.assertIsolated()
            turns += 1
        }
        XCTAssertFalse(rescued.value, "the read held the main thread")
        try await Self.release(fifo)
        let rows = try await reading.value
        XCTAssertEqual(rows, [])
        XCTAssertEqual(turns, 5)
        XCTAssertFalse(rescued.value, "the read held the main thread")
    }

    /// A flag two threads share.
    final class Locked: @unchecked Sendable {
        private let lock = NSLock()
        private var flag: Bool

        init(_ flag: Bool) {
            self.flag = flag
        }

        var value: Bool { lock.withLock { flag } }

        func set(_ next: Bool) {
            lock.withLock { flag = next }
        }
    }

    /// Opens the FIFO for writing once the scan reads it, writes one line and closes it.
    static func release(_ fifo: URL) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        var descriptor = open(fifo.path, O_WRONLY | O_NONBLOCK)
        while descriptor < 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            descriptor = open(fifo.path, O_WRONLY | O_NONBLOCK)
        }
        guard descriptor >= 0 else { return XCTFail("the scan never opened the slow transcript") }
        _ = Array("{}\n".utf8).withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        close(descriptor)
    }
}
