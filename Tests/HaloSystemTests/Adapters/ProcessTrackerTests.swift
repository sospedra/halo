import Darwin
import Foundation
import HaloKit
import HaloSystem
import XCTest

/// These tests start real processes and read the real process table. They need no network.
final class ProcessTrackerTests: XCTestCase {
    private static let markKey = "HALO_TEST_MARK"

    /// A copy of nc with an ad-hoc signature, in its own folder. macOS hides the environment of its own
    /// binaries, such as /usr/bin/nc, so this copy stands in for a third-party server, such as a dev server.
    private static let listener = Result { () throws -> URL in
        let copy = try temporaryFolder().appending(path: "nc")
        try FileManager.default.copyItem(atPath: "/usr/bin/nc", toPath: copy.path)
        try runCommand("/usr/bin/codesign", ["--force", "--sign", "-", copy.path])
        return copy
    }

    /// A tracker that claims the processes whose environment carries this test's mark, as a provider does.
    private func tracker(mark: String) -> DarwinProcessTracker {
        DarwinProcessTracker { $0.environment[Self.markKey] == mark }
    }

    /// The first scan reads every process of the machine once. The tests measure from after it.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(700))
    }

    /// Starts `command` in the background of a shell that exits at once, so launchd adopts it. Returns its PID.
    private func daemonize(_ command: String, mark: String) throws -> Int32 {
        let script = "\(command) </dev/null >/dev/null 2>&1 & echo $!"
        let pid = try XCTUnwrap(Int32(runCommand("/bin/sh", ["-c", script], environment: [Self.markKey: mark])))
        XCTAssertEqual(try runCommand("/bin/ps", ["-o", "ppid=", "-p", "\(pid)"]), "1", "launchd did not adopt the child")
        return pid
    }

    func test_R7_daemonizedChildSeenWithPortAndExit() async throws {
        let mark = UUID().uuidString
        let tracker = tracker(mark: mark)
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()
        let port = freePort()
        let nc = try Self.listener.get()

        let started = ContinuousClock.now
        let pid = try daemonize("\(nc.path) -l 127.0.0.1 \(port)", mark: mark)
        defer { kill(pid, SIGKILL) }
        let listening = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .ports([port]) }
        let elapsed = ContinuousClock.now - started

        let history = await seen.values.filter { $0.pid == pid }.map(\.change)
        XCTAssertNotNil(listening, "the tracker did not report port \(port) within 1 s. It saw \(history)")
        XCTAssertLessThanOrEqual(elapsed, .seconds(1))
        XCTAssertEqual(listening?.command, "nc")
        XCTAssertEqual(listening?.arguments, [nc.path, "-l", "127.0.0.1", "\(port)"])
        XCTAssertEqual(listening?.environment[Self.markKey], mark)

        kill(pid, SIGTERM)
        let exit = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .exited(status: 128 + SIGTERM) }
        XCTAssertNotNil(exit, "the tracker did not report the exit status within 1 s")
    }

    func test_R7_boundUdpPortIsSeenAndExitStatusCarriesTheSignal() async throws {
        let mark = UUID().uuidString
        let tracker = tracker(mark: mark)
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()
        let port = freePort(type: SOCK_DGRAM)

        let pid = try daemonize("\(try Self.listener.get().path) -u -l 127.0.0.1 \(port)", mark: mark)
        defer { kill(pid, SIGKILL) }
        let listening = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .ports([port]) }
        XCTAssertNotNil(listening, "the tracker did not report UDP port \(port) within 1 s")

        kill(pid, SIGKILL)
        let exit = await seen.first(within: .seconds(1)) { $0.pid == pid && $0.change == .exited(status: 128 + SIGKILL) }
        XCTAssertNotNil(exit)
    }

    /// The parent is claimed by its arguments. The child, a macOS binary with no readable environment,
    /// is tracked through its parent.
    func test_R7_childOfTrackedProcessIsTrackedWithItsExitCode() async throws {
        let token = UUID().uuidString
        let me = getpid()
        let tracker = DarwinProcessTracker(showsAfter: .zero) { $0.parent == me && $0.arguments.contains(token) }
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

    /// Rule 6: the stream shows a process once it has lived 2 s. One that exits before that is never shown,
    /// and neither is its exit. The parent that outlives it shows, with its own exit.
    func test_R7_processShowsAfterTwoSecondsAndAShortOneNever() async throws {
        let token = UUID().uuidString
        let me = getpid()
        let tracker = DarwinProcessTracker { $0.parent == me && $0.arguments.contains(token) }
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()

        let parent = Process()
        parent.executableURL = URL(filePath: "/bin/sh")
        parent.arguments = ["-c", "/bin/sleep 0.3; /bin/sleep 0.3; /bin/sleep 3.4; exit 0", token]
        let started = ContinuousClock.now
        try parent.run()
        let pid = parent.processIdentifier
        defer { parent.terminate() }

        let shown = await seen.first(within: .seconds(4)) { $0.pid == pid && $0.change == .new }
        let waited = ContinuousClock.now - started
        XCTAssertNotNil(shown, "a process that lived 2 s was not shown")
        XCTAssertGreaterThanOrEqual(waited, .milliseconds(1_900), "the process showed before it had lived 2 s")
        let ended = await seen.first(within: .seconds(4)) { $0.pid == pid && $0.change == .exited(status: 0) }
        XCTAssertNotNil(ended)
        let children = await seen.values.filter { $0.parent == pid }
        XCTAssertEqual(children.map(\.change), [.new, .exited(status: 0)], "only the child that lived 3.4 s shows")
    }

    func test_R7_unclaimedProcessesStayOutOfTheStream() async throws {
        let tracker = tracker(mark: UUID().uuidString)
        defer { tracker.stop() }
        let seen = Collected(tracker.sightings())
        try await settle()
        let port = freePort()

        let pid = try daemonize("\(try Self.listener.get().path) -l 127.0.0.1 \(port)", mark: "another-mark")
        defer { kill(pid, SIGKILL) }
        let stray = await seen.first(within: .seconds(1)) { $0.pid == pid }
        XCTAssertNil(stray)
    }

    func test_R7_laterStreamReceivesTheProcessesAlreadyTracked() async throws {
        let mark = UUID().uuidString
        let tracker = tracker(mark: mark)
        defer { tracker.stop() }
        let first = Collected(tracker.sightings())
        try await settle()
        let port = freePort()
        let pid = try daemonize("\(try Self.listener.get().path) -l 127.0.0.1 \(port)", mark: mark)
        defer { kill(pid, SIGKILL) }
        let listening = await first.first(within: .seconds(1)) { $0.pid == pid && $0.change == .ports([port]) }
        XCTAssertNotNil(listening)

        let late = Collected(tracker.sightings())
        let replayed = await late.first(within: .milliseconds(200)) { $0.pid == pid && $0.change == .ports([port]) }
        XCTAssertNotNil(replayed)
    }

    func test_R7_stoppedTrackerFinishesItsStreams() async throws {
        let tracker = tracker(mark: UUID().uuidString)
        let open = tracker.sightings()
        tracker.stop()
        let late = tracker.sightings()

        var openIterator = open.makeAsyncIterator()
        var lateIterator = late.makeAsyncIterator()
        let fromOpen = await openIterator.next()
        let fromLate = await lateIterator.next()
        XCTAssertNil(fromOpen)
        XCTAssertNil(fromLate)
    }
}
