import Darwin
import Foundation
import HaloKit
import HaloSystem
import XCTest

/// A process table in memory. A signalled process leaves it, unless the test says it ignores that signal.
final class FakeProcesses: @unchecked Sendable {
    struct Entry {
        var parent: Int32
        var started: Date
        var ignores: Set<Int32> = []
    }

    private let lock = NSLock()
    private var table: [Int32: Entry] = [:]
    private var log: [(pid: Int32, signal: Int32)] = []

    func add(_ pid: Int32, parent: Int32, started: Date, ignores: Set<Int32> = []) {
        lock.withLock { table[pid] = Entry(parent: parent, started: started, ignores: ignores) }
    }

    var signals: [Int32: [Int32]] {
        lock.withLock { log.reduce(into: [:]) { $0[$1.pid, default: []].append($1.signal) } }
    }

    var order: [Int32] { lock.withLock { log.map(\.pid) } }
    var running: Set<Int32> { lock.withLock { Set(table.keys) } }

    var probe: ProcessProbe {
        ProcessProbe(
            parents: { self.lock.withLock { self.table.mapValues(\.parent) } },
            started: { pid in self.lock.withLock { self.table[pid]?.started } },
            signal: { pid, signal in
                self.lock.withLock {
                    self.log.append((pid, signal))
                    if self.table[pid]?.ignores.contains(signal) == false { self.table[pid] = nil }
                }
            },
            pause: { _ in }
        )
    }
}

/// Round 1, item 4: End session stops the session's process and every process it started, and no other.
final class ProcessEnderTests: XCTestCase {
    let seen = Date(timeIntervalSince1970: 1_797_300_000)

    func mark(_ pid: Int32, agent: Bool = false) -> ProcessMark { ProcessMark(pid: pid, seen: seen, isAgent: agent) }

    /// Session 100 with a shell 110 that runs a server 111, an orphan 200 with a child 201, and another session 300.
    func table() -> FakeProcesses {
        let processes = FakeProcesses()
        let before = seen.addingTimeInterval(-60)
        for (pid, parent) in [(100, 50), (110, 100), (111, 110), (200, 1), (201, 200), (300, 50), (310, 300)] as [(Int32, Int32)] {
            processes.add(pid, parent: parent, started: before)
        }
        return processes
    }

    func test_endInterruptsTheAgentAndTerminatesEveryProcessUnderTheMarks() async {
        let processes = table()
        let stopped = await ProcessEnder(probe: processes.probe).end([mark(100, agent: true), mark(200)])
        XCTAssertTrue(stopped)
        XCTAssertEqual(processes.signals, [100: [SIGINT], 110: [SIGTERM], 111: [SIGTERM], 200: [SIGTERM], 201: [SIGTERM]])
        XCTAssertEqual(processes.running, [300, 310], "the other session and its process still run")
        let order = processes.order
        XCTAssertLessThan(order.firstIndex(of: 111) ?? 99, order.firstIndex(of: 110) ?? 0, "a child before its parent")
        XCTAssertLessThan(order.firstIndex(of: 110) ?? 99, order.firstIndex(of: 100) ?? 0)
    }

    func test_aProcessThatStartedAfterTheMarkIsNeverSignalled() async {
        let processes = table()
        processes.add(100, parent: 50, started: seen.addingTimeInterval(3600))
        let ender = ProcessEnder(probe: processes.probe)
        XCTAssertFalse(ender.isRunning(mark(100)), "another program took the PID")
        XCTAssertTrue(ender.isRunning(mark(200)))
        XCTAssertFalse(ender.isRunning(mark(999)), "no such process")
        let stopped = await ender.end([mark(100, agent: true)])
        XCTAssertTrue(stopped, "nothing of the session runs")
        XCTAssertEqual(processes.signals, [:], "not the new owner of the PID, and not the processes under it")
    }

    func test_aProcessThatIgnoresTheFirstSignalIsKilled() async {
        let processes = table()
        processes.add(111, parent: 110, started: seen.addingTimeInterval(-60), ignores: [SIGTERM])
        let stopped = await ProcessEnder(probe: processes.probe).end([mark(100, agent: true)])
        XCTAssertTrue(stopped)
        XCTAssertEqual(processes.signals[111], [SIGTERM, SIGKILL])
        XCTAssertEqual(processes.signals[110], [SIGTERM], "a process that left gets no second signal")
    }

    func test_endSaysSoWhenAProcessSurvives() async {
        let processes = table()
        processes.add(200, parent: 1, started: seen.addingTimeInterval(-60), ignores: [SIGTERM, SIGKILL])
        let stopped = await ProcessEnder(probe: processes.probe).end([mark(200)])
        XCTAssertFalse(stopped)
    }

    func test_endNeverSignalsLaunchdOrItself() async {
        let processes = table()
        processes.add(getpid(), parent: 100, started: seen.addingTimeInterval(-60))
        _ = await ProcessEnder(probe: processes.probe).end([mark(1), mark(0), mark(100, agent: true)])
        XCTAssertNil(processes.signals[1])
        XCTAssertNil(processes.signals[0])
        XCTAssertNil(processes.signals[getpid()])
    }

    /// The real table and real signals, on a shell and its child that this test starts itself.
    func test_endStopsARealProcessTreeThisTestStarted() async throws {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sleep 300 & wait"]
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
        defer { if shell.isRunning { shell.terminate() } }
        let pid = shell.processIdentifier
        let child = try await firstChild(of: pid)
        var ender = ProcessEnder()
        ender.grace = .seconds(5)
        XCTAssertTrue(ender.isRunning(ProcessMark(pid: pid, seen: Date())))
        XCTAssertFalse(ender.isRunning(ProcessMark(pid: pid, seen: Date().addingTimeInterval(-3600))), "it started after that mark")

        let stopped = await ender.end([ProcessMark(pid: pid, seen: Date())])
        XCTAssertTrue(stopped)
        shell.waitUntilExit()
        XCTAssertFalse(shell.isRunning)
        XCTAssertNil(ProcessProbe.system.started(child), "the sleep under the shell is gone too")
    }

    private func firstChild(of pid: Int32) async throws -> Int32 {
        for _ in 0..<200 {
            if let child = ProcessProbe.system.parents().first(where: { $0.value == pid })?.key { return child }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw XCTSkip("the shell started no child")
    }
}
