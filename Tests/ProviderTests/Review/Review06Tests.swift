import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// Finding 06: `Int(Double)` and `Int32(Double)` trap on a number out of range, so one odd line crashed Halo
/// before the offset was saved, and every relaunch crashed again.
final class Review06Tests: XCTestCase {
    static let session = "5f2c0000-0000-4000-8000-000000000006"

    func tokens(_ harness: ProviderHarness) -> [TokenCount] {
        harness.events.compactMap { event in
            guard case .measured(.tokens(let count)) = event.kind else { return nil }
            return count
        }
    }

    /// A count out of range, below zero or not finite counts as 0. A fraction drops its decimals.
    func test_review06_transcriptTokenCountOutOfRangeCountsAsZero() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let usage = #"{"input_tokens":1e19,"output_tokens":7,"cache_read_input_tokens":-3,"cache_creation_input_tokens":2.5}"#
        let odd = #"{"type":"assistant","uuid":"u-1","timestamp":"2026-12-16T18:00:01.000Z","message":{"id":"msg_1","model":"claude-haiku-5-5","usage":"#
            + usage + "}}\n"
        let next = #"{"type":"assistant","uuid":"u-2","timestamp":"2026-12-16T18:00:02.000Z","message":{"id":"msg_2","model":"claude-haiku-5-5","usage":{"input_tokens":4,"output_tokens":5}}}"#
            + "\n"
        try ProviderHarness.write(Data((odd + next).utf8), to: harness.transcript(Self.session))
        try await harness.waitFor("both messages") { _ in self.tokens(harness).count == 2 }
        XCTAssertEqual(tokens(harness), [TokenCount(input: 0, output: 7, cacheRead: 0, cacheWrite: 2), TokenCount(input: 4, output: 5)])
        await harness.stop()
    }

    /// A roster PID that is not a whole positive number in range names no process.
    func test_review06_rosterPIDOutOfRangeNamesNoProcess() async throws {
        let entries = [("5f2c0000-0000-4000-8000-0000000000a1", "1e19"), ("5f2c0000-0000-4000-8000-0000000000a2", "-4"),
                       ("5f2c0000-0000-4000-8000-0000000000a3", "2.5"), ("5f2c0000-0000-4000-8000-0000000000a4", "4242")]
        let roster = "[" + entries.map { #"{"sessionId":"\#($0.0)","pid":\#($0.1),"kind":"background","cwd":"/Users/dev/code/lantern"}"# }
            .joined(separator: ",") + "]"
        var setup = ProviderHarness.Setup(binary: true)
        setup.roster = { _ in Data(roster.utf8) }
        let harness = try ProviderHarness(setup)
        try await harness.start()
        let appeared = Set(harness.events.filter { $0.kind.name == "appeared" }.map(\.subject))
        XCTAssertEqual(appeared, Set(entries.map { NodeID("claude-code/session/\($0.0)") }))
        let pids = harness.events.compactMap { event -> Int32? in
            guard case .measured(.pid(let pid)) = event.kind else { return nil }
            return pid
        }
        XCTAssertEqual(pids, [4242])
        await harness.stop()
    }
}
