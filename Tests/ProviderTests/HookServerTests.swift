import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

final class HookServerTests: XCTestCase {
    func test_C1_hookAnswersWithinOneMillisecond() async throws {
        try XCTSkipIf(Build.debug, "The 1 ms budget is measured in release builds only.")
        let harness = try ProviderHarness()
        try await harness.start()
        let http = harness.http
        let path = "/h/\(harness.token)"
        let payload = try Fixture.hook("PreToolUse")
        for _ in 0..<200 { _ = try http.send("POST", path, body: payload) }
        var samples: [Duration] = []
        for _ in 0..<2_000 {
            let start = ContinuousClock.now
            let reply = try http.send("POST", path, body: payload)
            samples.append(ContinuousClock.now - start)
            XCTAssertEqual(reply.status, 204)
        }
        let sorted = samples.sorted()
        let p99 = sorted[sorted.count * 99 / 100]
        print("C1 hook answer: p50 \(sorted[sorted.count / 2]), p99 \(p99), max \(sorted.last ?? .zero)")
        XCTAssertLessThan(p99, .milliseconds(1))
        await harness.stop()
    }

    func test_C1_requestWithoutTheTokenGets404() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let payload = try Fixture.hook("Stop")
        XCTAssertEqual(try harness.http.send("POST", "/h/wrong", body: payload).status, 404)
        XCTAssertEqual(try harness.http.send("POST", "/h", body: payload).status, 404)
        XCTAssertEqual(try harness.http.send("POST", "/h/\(harness.token)/more", body: payload).status, 404)
        XCTAssertEqual(try harness.http.send("GET", "/h/\(harness.token)").status, 200)
        XCTAssertEqual(try harness.post(payload).status, 204)
        try await harness.waitFor("the Stop event") { $0.contains { $0.kind.name == "turnEnded" } }
        XCTAssertEqual(harness.events.filter { $0.kind.name == "turnEnded" }.count, 1)
        await harness.stop()
    }

    func test_C1_heldPermissionPassesOnTheNextHookOfItsSession() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        _ = try harness.post(Fixture.hook("PreToolUse"))
        let request = try Fixture.edited(Fixture.hook("PermissionRequest"), ["session_id": Self.lanternSession])
        let held = harness.postHeld(request)
        try await harness.waitFor("blocked") { $0.contains { $0.kind.name == "blocked" } }
        _ = try harness.post(Fixture.hook("Notification").edited(["session_id": Self.lanternSession]))
        try await harness.waitFor("the notification") { $0.contains { $0.kind.name == "unknown" } }
        XCTAssertFalse(harness.events.contains { $0.kind.name == "unblocked" })
        _ = try harness.post(Fixture.hook("PostToolUse"))
        let reply = await held.value
        XCTAssertEqual(reply?.status, 204)
        XCTAssertEqual(reply?.body, Data())
        let kinds = harness.events.map(\.kind.name).filter { ["blocked", "unblocked", "toolEnded"].contains($0) }
        XCTAssertEqual(kinds, ["blocked", "unblocked", "toolEnded"])
        await harness.stop()
    }

    func test_C1_heldPermissionPassesWhenTheProviderStops() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let held = harness.postHeld(try Fixture.hook("PermissionRequest"))
        try await harness.waitFor("blocked") { $0.contains { $0.kind.name == "blocked" } }
        await harness.stop()
        let reply = await held.value
        XCTAssertEqual(reply?.status, 204)
    }

    func test_C2_sessionStartArrivesThroughTheCommandRoute() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let path = "/s/\(harness.token)?pid=94488&sock=/tmp/cc-socks/94488.sock&tok=MESSAGINGTOKEN"
        let reply = try harness.http.send("POST", path, body: Fixture.hook("SessionStart"))
        XCTAssertEqual(reply.status, 204)
        try await harness.waitFor("appeared") { $0.contains { $0.kind.name == "appeared" } }
        let appeared = harness.events.first { $0.kind.name == "appeared" }
        XCTAssertEqual(appeared?.subject, NodeID("claude-code/session/34ad9b6b-5874-4e57-9661-f3773dbdfe8e"))
        await harness.stop()
    }

    /// No input from outside crashes the provider: a command route whose PID is 0, -1 or past Int32, socket files
    /// named 0.sock and -1.sock, and a status line with numbers no count can hold. The server answers the next hook.
    func test_C1_badPIDsAndWildNumbersNeverStopTheServer() async throws {
        let harness = try ProviderHarness { paths in
            let sockets = paths.socketFolders[0]
            try FileManager.default.createDirectory(at: sockets, withIntermediateDirectories: true)
            for name in ["0.sock", "-1.sock"] { try Data().write(to: sockets.appending(path: name)) }
        }
        try await harness.start()
        let start = try Fixture.hook("SessionStart")
        for pid in ["0", "-1", "99999999999"] {
            let path = "/s/\(harness.token)?pid=\(pid)&sock=/tmp/cc-socks/\(pid).sock&tok=MESSAGINGTOKEN"
            XCTAssertEqual(try harness.http.send("POST", path, body: start).status, 204)
        }
        let wild: [String: Any] = ["total_cost_usd": 1e300, "total_lines_added": 1e300, "total_lines_removed": -1e300]
        let status = try Data(contentsOf: Fixture.measured.appending(path: "statusline.json")).edited(["cost": wild])
        XCTAssertEqual(try harness.http.send("POST", "/t/\(harness.token)", body: status).status, 204)
        XCTAssertEqual(try harness.post(Fixture.hook("Stop")).status, 204)
        try await harness.waitFor("the Stop after the bad inputs") { $0.contains { $0.kind.name == "turnEnded" } }
        let lines = harness.events.compactMap { event -> LineChange? in
            guard case .measured(.lines(let change)) = event.kind else { return nil }
            return change
        }
        XCTAssertEqual(lines, [LineChange(added: 1_000_000_000_000, removed: 0)])
        await harness.stop()
    }

    static let lanternSession = "34ad9b6b-5874-4e57-9661-f3773dbdfe8e"
}

extension Data {
    func edited(_ changes: [String: Any]) throws -> Data {
        try Fixture.edited(self, changes)
    }
}

/// Decision 9.21: budget tests measure in release builds only.
enum Build {
    #if DEBUG
    static let debug = true
    #else
    static let debug = false
    #endif
}
