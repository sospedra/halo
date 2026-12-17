import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// A gate the provider's boot waits on. The roster run of the first scan passes it only once the test opens it.
final class BootGate: @unchecked Sendable {
    private let lock = NSLock()
    private var reached = false
    private var opened = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    var isReached: Bool { lock.withLock { reached } }

    func pass() async {
        await withCheckedContinuation { continuation in
            let go = lock.withLock {
                reached = true
                if !opened { waiting.append(continuation) }
                return opened
            }
            if go { continuation.resume() }
        }
    }

    func open() {
        let released = lock.withLock {
            opened = true
            defer { waiting = [] }
            return waiting
        }
        for continuation in released { continuation.resume() }
    }
}

/// Finding 03: each 64 KB chunk searched the whole unread line again, the reader held the whole file,
/// and the hook server bound only after the first scan, so hooks failed open while it ran.
final class Review03Tests: XCTestCase {
    static let session = "5f2c0000-0000-4000-8000-000000000033"

    func tokens(_ harness: ProviderHarness) -> [Event] {
        harness.events.filter { event in
            guard case .measured(.tokens) = event.kind else { return false }
            return true
        }
    }

    /// Hooks are live while the first scan still runs, so none fails open during a long catch-up.
    func test_review03_hookServerListensBeforeTheFirstScanEnds() async throws {
        let gate = BootGate()
        var setup = ProviderHarness.Setup(binary: true)
        setup.roster = { _ in
            await gate.pass()
            return nil
        }
        let harness = try ProviderHarness(setup)
        addTeardownBlock {
            gate.open()
            await harness.stop()
        }
        harness.begin()
        try await harness.waitFor("the first scan to reach the roster") { _ in gate.isReached }
        XCTAssertFalse(harness.events.contains { $0.kind == .lifecycle(.caughtUp) })
        let port = try XCTUnwrap(harness.provider.hookPort, "the hook server waits for the first scan")
        let prompt = try Fixture.hook("UserPromptSubmit")
        XCTAssertEqual(try LocalHTTP(port: port).send("POST", "/h/\(harness.token)", body: prompt).status, 204)
        try await harness.waitFor("the hook's turn") { $0.contains { $0.kind.name == "turnStarted" } }
        gate.open()
        try await harness.waitFor("the first scan") { $0.contains { $0.kind == .lifecycle(.caughtUp) } }
    }

    /// A 32 MB line reads in one pass. Before, it took half a minute.
    func test_review03_hugeLineReadsInOnePass() async throws {
        let harness = try ProviderHarness()
        let huge = try TranscriptTests.assistant(1, text: String(repeating: "lantern ", count: 4 << 20), session: Self.session)
        XCTAssertGreaterThan(huge.count, 32 << 20)
        try ProviderHarness.write(huge + TranscriptTests.assistant(2, session: Self.session), to: harness.transcript(Self.session))
        let clock = ContinuousClock()
        let took = try await clock.measure { try await harness.start() }
        XCTAssertEqual(tokens(harness).map(\.id.raw), ["msg:msg_1/measured.tokens", "msg:msg_2/measured.tokens"])
        XCTAssertLessThan(took, .seconds(10))
        await harness.stop()
    }

    /// C4: a line over 1 MB keeps its keys, also those written after its body, and skips the body.
    func test_review03_hugeLineKeepsTheKeysAroundItsBody() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let body = String(repeating: "meridian ", count: 250_000)
        let line = #"{"type":"assistant","message":{"id":"msg_9","model":"claude-haiku-5-5","content":[{"type":"text","text":""#
            + body + #""}],"usage":{"input_tokens":3,"output_tokens":9}},"toolUseResult":{"stdout":""# + body
            + #""},"uuid":"uuid-9","timestamp":"2026-12-16T18:09:09.000Z"}"# + "\n"
        XCTAssertGreaterThan(line.utf8.count, 4 << 20)
        try ProviderHarness.write(Data(line.utf8) + TranscriptTests.assistant(10, session: Self.session), to: harness.transcript(Self.session))
        try await harness.waitFor("both messages") { _ in self.tokens(harness).count >= 2 }
        let first = try XCTUnwrap(tokens(harness).first)
        XCTAssertEqual(first.kind, .measured(.tokens(TokenCount(input: 3, output: 9))))
        XCTAssertEqual(first.at, Fixture.date("2026-12-16T18:09:09.000Z"))
        await harness.stop()
    }
}
