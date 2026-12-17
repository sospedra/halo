import Foundation
import HaloKit
import HaloSystem
import XCTest

/// A process table a test writes: each process with its parent, its terminal and its environment.
final class FakeProcesses: ProcessReader, @unchecked Sendable {
    struct Entry {
        var parent: Int32?
        var tty: String?
        var environment: [String: String] = [:]
    }

    private let lock = NSLock()
    private var table: [Int32: Entry] = [:]

    func add(_ pid: Int32, parent: Int32?, tty: String? = nil, environment: [String: String] = [:]) {
        lock.withLock { table[pid] = Entry(parent: parent, tty: tty, environment: environment) }
    }

    func tty(of pid: Int32) -> String? { lock.withLock { table[pid]?.tty } }
    func parent(of pid: Int32) -> Int32? { lock.withLock { table[pid]?.parent } }
    func environment(of pid: Int32) -> [String: String] { lock.withLock { table[pid]?.environment ?? [:] } }
}

/// The apps of a test: which process is which app, which apps run, and every activation asked.
final class FakeApps: RunningApps, @unchecked Sendable {
    private let lock = NSLock()
    private var bundles: [Int32: String] = [:]
    private var running: Set<String> = []
    private var log: [String] = []

    var activated: [String] { lock.withLock { log } }

    func run(_ bundle: String, as pid: Int32? = nil) {
        lock.withLock {
            running.insert(bundle)
            if let pid { bundles[pid] = bundle }
        }
    }

    func bundle(of pid: Int32) -> String? { lock.withLock { bundles[pid] } }

    func activate(_ bundle: String) async -> Bool {
        lock.withLock {
            guard running.contains(bundle) else { return false }
            log.append(bundle)
            return true
        }
    }
}

/// A command runner that records every call. A call fails when one of its words is in `failing`.
final class FakeCommands: CommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [[String]] = []
    private let outputs: [String: String]
    private let failing: Set<String>

    /// `outputs` answers a call by one of its words, such as "inspect".
    init(outputs: [String: String] = [:], failing: Set<String> = []) {
        self.outputs = outputs
        self.failing = failing
    }

    /// Each call as its executable path and its arguments.
    var calls: [[String]] { lock.withLock { log } }

    func run(_ executable: URL, _ arguments: [String], in folder: URL?) async -> CommandOutput? {
        lock.withLock { log.append([executable.path] + arguments) }
        guard failing.isDisjoint(with: arguments) else { return CommandOutput(status: 3, output: Data()) }
        let text = arguments.lazy.compactMap { self.outputs[$0] }.first ?? ""
        return CommandOutput(status: 0, output: Data(text.utf8))
    }
}

/// One Mac of a test: its processes, its apps, and the bridges on fake runners.
struct Desk {
    static let session: Int32 = 4242
    static let tty = "/dev/ttys004"

    let processes = FakeProcesses()
    let apps = FakeApps()
    var scripts = FakeScriptRunner([:])
    var commands = FakeCommands()

    var probe: TerminalProbe { TerminalProbe(reader: processes, apps: apps, own: 900) }

    var bridges: [any TerminalBridge] {
        var runners = Terminals.Runners()
        runners.scripts = scripts
        runners.commands = commands
        return Terminals.bridges(probe: probe, runners: runners)
    }

    /// The first bridge that knows the process answers, as the runtime asks them.
    func locate(_ pid: Int32 = Desk.session) async -> TerminalRef? {
        for bridge in bridges {
            if let ref = await bridge.locate(pid: pid, tty: nil) { return ref }
        }
        return nil
    }

    /// The reference of the session. It throws when no bridge knows the session.
    func found() async throws -> TerminalRef {
        let ref = await locate()
        return try XCTUnwrap(ref)
    }

    /// The bridge the reference names brings it to the front, as the runtime runs a focus.
    func focus(_ ref: TerminalRef) async -> Bool {
        guard let bridge = bridges.first(where: { $0.id == ref.bridge }) else { return false }
        return await bridge.focus(ref)
    }

    /// A session in a terminal whose app starts the shell itself: app, login, shell, session.
    func sessionUnderApp(_ bundle: String, environment: [String: String] = [:]) {
        apps.run(bundle, as: 500)
        processes.add(500, parent: 1)
        shell(under: 500, environment: environment)
    }

    /// A session in an editor's terminal: app, a helper that is no app, shell, session.
    func sessionUnderHelper(of bundle: String) {
        apps.run(bundle, as: 500)
        processes.add(500, parent: 1)
        processes.add(510, parent: 500)
        shell(under: 510, environment: [:])
    }

    /// A session under a terminal's server that launchd adopted: server, login, shell, session.
    func sessionUnderServer(_ serverEnvironment: [String: String] = [:], environment: [String: String]) {
        processes.add(520, parent: 1, environment: serverEnvironment)
        shell(under: 520, environment: serverEnvironment.merging(environment) { $1 })
    }

    private func shell(under host: Int32, environment: [String: String]) {
        processes.add(501, parent: host, tty: Desk.tty, environment: environment)
        processes.add(502, parent: 501, tty: Desk.tty, environment: environment)
        processes.add(Desk.session, parent: 502, tty: Desk.tty, environment: environment)
    }
}
