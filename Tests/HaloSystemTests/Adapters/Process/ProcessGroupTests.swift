import Darwin
import Foundation
import HaloKit
import HaloSystem
import XCTest

/// Decision 9.18 in the tracker: the process group rule, and parents before their children.
/// These tests start real processes and read the real process table. They need no network.
final class ProcessGroupTests: XCTestCase {
    /// A copy of nc with an ad-hoc signature, so macOS shows its environment as it does for a dev server.
    private static let listener = Result { () throws -> URL in
        let copy = try temporaryFolder().appending(path: "nc")
        try FileManager.default.copyItem(atPath: "/usr/bin/nc", toPath: copy.path)
        try runCommand("/usr/bin/codesign", ["--force", "--sign", "-", copy.path])
        return copy
    }

    /// The first scan reads every process of the machine once. The tests measure from after it.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(700))
    }

    /// A shell starts a claimed job, waits, starts a listener and exits, so launchd adopts the listener.
    /// The listener is read after its shell is gone: only the process group links it to the claimed job.
    func test_R7_orphanInTheGroupOfATrackedProcessIsTracked() async throws {
        let shell = Process()
        let claimedParent = PID()
        let tracker = DarwinProcessTracker { $0.parent == claimedParent.value }
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()
        let port = freePort()
        let nc = try Self.listener.get()

        let job = "sleep 5 </dev/null >/dev/null 2>&1 & echo $!; sleep 0.8"
        let listener = "(exec \(nc.path) -l 127.0.0.1 \(port)) </dev/null >/dev/null 2>&1 & echo $!"
        let output = Pipe()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "\(job); \(listener)"]
        shell.standardOutput = output
        try shell.run()
        claimedParent.value = shell.processIdentifier
        let pids = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(whereSeparator: \.isNewline).compactMap { Int32($0) }
        defer { pids.forEach { kill($0, SIGKILL) } }
        let pid = try XCTUnwrap(pids.last)
        let listening = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .ports([port]) }

        XCTAssertNotNil(listening, "the orphan in the group of a tracked process was not tracked")
        XCTAssertEqual(listening?.command, "nc")
        let first = await seen.first(within: .zero) { $0.pid == pid }
        XCTAssertEqual(first?.parent, 1)
    }

    /// A stream that opens late gets the tracked processes again, each parent before its children.
    func test_R7_lateStreamGetsParentsBeforeChildren() async throws {
        let token = UUID().uuidString
        let me = getpid()
        let tracker = DarwinProcessTracker(showsAfter: .zero) { $0.parent == me && $0.arguments.contains(token) }
        defer { tracker.stop() }
        let first = Collected(tracker.sightings())
        try await settle()

        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sh -c 'sleep 3; :' & wait", token]
        try shell.run()
        defer { shell.terminate() }
        let top = shell.processIdentifier
        let grandchild = await first.first(within: .seconds(2)) { $0.parent != top && $0.parent != me && $0.command == "sleep" }
        let middle = try XCTUnwrap(grandchild?.parent)

        let late = Collected(tracker.sightings())
        _ = await late.first(within: .milliseconds(200)) { $0.pid == grandchild?.pid }
        let order = await late.values.map(\.pid)
        let index = { (pid: Int32) in order.firstIndex(of: pid) ?? -1 }
        XCTAssertLessThan(index(top), index(middle))
        XCTAssertLessThan(index(middle), index(grandchild?.pid ?? 0))
        XCTAssertGreaterThanOrEqual(index(top), 0)
    }
}

/// A PID that the test sets after the tracker starts.
private final class PID: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int32 = -1

    var value: Int32 {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
