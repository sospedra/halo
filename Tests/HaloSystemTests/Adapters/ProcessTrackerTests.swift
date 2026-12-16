import Darwin
import Foundation
import HaloKit
import HaloSystem
import XCTest

/// These tests start real processes and read the real process table. They need no network.
///
/// macOS hides the environment of its own binaries, such as /bin/sh and /usr/bin/nc, from KERN_PROCARGS2.
/// So the tests claim a shell by its arguments, as a provider claims its agent's process, and the tracker
/// follows the shell's children through the parent chain.
final class ProcessTrackerTests: XCTestCase {
    /// A tracker that claims the shells this test starts: this process is their parent, and their arguments carry the token.
    private func tracker(token: String) -> DarwinProcessTracker {
        let me = getpid()
        return DarwinProcessTracker { $0.parent == me && $0.arguments.contains(token) }
    }

    /// The first scan reads every process of the machine once. The tests measure from after it.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(700))
    }

    /// A claimed shell waits until the tracker knows it, starts `command` in the background and exits,
    /// so launchd adopts the command. Returns the command's PID after the shell is gone.
    private func daemonize(_ command: String, token: String) throws -> Int32 {
        let script = "sleep 1.2; \(command) </dev/null >/dev/null 2>&1 & echo $!"
        return try XCTUnwrap(Int32(runCommand("/bin/sh", ["-c", script, token])))
    }

    func test_R7_daemonizedChildSeenWithPortAndExit() async throws {
        let token = UUID().uuidString
        let tracker = tracker(token: token)
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()
        let port = freePort()

        let pid = try daemonize("/usr/bin/nc -l 127.0.0.1 \(port)", token: token)
        let started = ContinuousClock.now
        defer { kill(pid, SIGKILL) }
        let listening = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .ports([port]) }
        let elapsed = ContinuousClock.now - started

        let history = await seen.values.filter { $0.pid == pid }.map(\.change)
        XCTAssertNotNil(listening, "the tracker did not report port \(port) within 1 s. It saw \(history)")
        XCTAssertLessThanOrEqual(elapsed, .seconds(1))
        XCTAssertEqual(listening?.command, "nc")
        XCTAssertEqual(listening?.arguments, ["/usr/bin/nc", "-l", "127.0.0.1", "\(port)"])

        kill(pid, SIGTERM)
        let exit = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .exited(status: 128 + SIGTERM) }
        XCTAssertNotNil(exit, "the tracker did not report the exit status within 1 s")
    }

    func test_R7_boundUdpPortIsSeenAndExitStatusCarriesTheSignal() async throws {
        let token = UUID().uuidString
        let tracker = tracker(token: token)
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()
        let port = freePort(type: SOCK_DGRAM)

        let pid = try daemonize("/usr/bin/nc -u -l 127.0.0.1 \(port)", token: token)
        defer { kill(pid, SIGKILL) }
        let listening = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .ports([port]) }
        XCTAssertNotNil(listening, "the tracker did not report UDP port \(port) within 1 s")

        kill(pid, SIGKILL)
        let exit = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .exited(status: 128 + SIGKILL) }
        XCTAssertNotNil(exit)
    }

    func test_R7_childOfTrackedProcessIsTrackedWithItsExitCode() async throws {
        let token = UUID().uuidString
        let tracker = tracker(token: token)
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()

        let folder = try temporaryFolder()
        let parent = Process()
        parent.executableURL = URL(filePath: "/bin/sh")
        parent.arguments = ["-c", "sleep 1; /bin/sh -c 'sleep 0.4; exit 3'; exit 0", token]
        parent.currentDirectoryURL = folder
        try parent.run()
        let pid = parent.processIdentifier
        defer { parent.terminate() }

        let child = await seen.first(within: .seconds(3)) { $0.parent == pid && $0.change == .exited(status: 3) }
        XCTAssertNotNil(child, "the child of a tracked process was not tracked to its exit")
        XCTAssertEqual(child?.folder, folder.path)
        let parentExit = await seen.first(within: .seconds(2)) { $0.pid == pid && $0.change == .exited(status: 0) }
        XCTAssertNotNil(parentExit)
    }

    func test_R7_unclaimedProcessesStayOutOfTheStream() async throws {
        let tracker = tracker(token: UUID().uuidString)
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()

        let pid = try daemonize("/bin/sleep 0.3", token: "another-token")
        defer { kill(pid, SIGKILL) }
        let stray = await seen.first(within: .seconds(1)) { $0.pid == pid }
        XCTAssertNil(stray)
    }

    func test_R7_laterStreamReceivesTheProcessesAlreadyTracked() async throws {
        let token = UUID().uuidString
        let tracker = tracker(token: token)
        defer { tracker.stop() }
        let first = Collected(tracker.sightings())
        try await settle()
        let port = freePort()
        let pid = try daemonize("/usr/bin/nc -l 127.0.0.1 \(port)", token: token)
        defer { kill(pid, SIGKILL) }
        _ = await first.first(within: .seconds(1)) { $0.pid == pid && $0.change == .ports([port]) }

        let late = Collected(tracker.sightings())
        let replayed = await late.first(within: .milliseconds(200)) { $0.pid == pid && $0.change == .ports([port]) }
        XCTAssertNotNil(replayed)
    }
}
