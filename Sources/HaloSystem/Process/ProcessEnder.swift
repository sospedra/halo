import Darwin
import Foundation
import HaloKit

/// What the ender reads from the process table and does to it. Tests pass a fake, so they signal no real process.
public struct ProcessProbe: Sendable {
    /// Every process this user can read: its PID and the PID of its parent.
    public var parents: @Sendable () -> [Int32: Int32]
    /// When the process started. Nil when no running process has the PID.
    public var started: @Sendable (Int32) -> Date?
    /// Sends one signal to one process.
    public var signal: @Sendable (_ pid: Int32, _ signal: Int32) -> Void
    public var pause: @Sendable (Duration) async -> Void

    public init(
        parents: @escaping @Sendable () -> [Int32: Int32], started: @escaping @Sendable (Int32) -> Date?,
        signal: @escaping @Sendable (Int32, Int32) -> Void, pause: @escaping @Sendable (Duration) async -> Void
    ) {
        self.parents = parents
        self.started = started
        self.signal = signal
        self.pause = pause
    }

    /// libproc and kill(2).
    public static let system = ProcessProbe(
        parents: {
            let births = ProcessTable.allPIDs().compactMap { pid in ProcessTable.birth(of: pid).map { (pid, $0.parent) } }
            return Dictionary(births, uniquingKeysWith: { first, _ in first })
        },
        started: { ProcessTable.birth(of: $0)?.started },
        signal: { pid, signal in _ = kill(pid, signal) },
        pause: { try? await Task.sleep(for: $0) }
    )
}

/// Stops the processes of an end command (round 1, item 4): the session's own process and the ones it started,
/// each with every process under it.
///
/// 1. A mark counts only while its PID holds a process that started before Halo last saw the node change.
///    A later start means another program took the PID, and that program is never signalled.
/// 2. The agent takes SIGINT, which ends a Claude Code session cleanly (M0 fact 9). Every other process takes
///    SIGTERM, the deepest first.
/// 3. What still runs after `grace` takes SIGKILL.
public struct ProcessEnder: Sendable {
    /// A start time has whole microseconds and an event time comes later, so a small slack is enough.
    public static let tolerance: TimeInterval = 2

    public var probe: ProcessProbe
    public var grace: Duration = .seconds(10)
    public var killGrace: Duration = .seconds(2)
    public var poll: Duration = .milliseconds(100)

    public init(probe: ProcessProbe = .system) {
        self.probe = probe
    }

    public func isRunning(_ mark: ProcessMark) -> Bool {
        guard mark.pid > 1, let started = probe.started(mark.pid) else { return false }
        return started <= mark.seen.addingTimeInterval(Self.tolerance)
    }

    /// True when none of the processes runs at the end.
    public func end(_ marks: [ProcessMark]) async -> Bool {
        let known = marks.filter(isRunning)
        let agents = Set(known.filter(\.isAgent).map(\.pid))
        let targets = Self.family(of: known.map(\.pid), in: probe.parents())
        for pid in targets { probe.signal(pid, agents.contains(pid) ? SIGINT : SIGTERM) }
        if await gone(targets, within: grace) { return true }
        for pid in running(targets) { probe.signal(pid, SIGKILL) }
        return await gone(targets, within: killGrace)
    }

    /// The roots and every process under them, the deepest first. Never launchd, and never this process.
    static func family(of roots: [Int32], in parents: [Int32: Int32]) -> [Int32] {
        let children = Dictionary(grouping: parents.keys, by: { parents[$0] ?? 0 })
        var order: [Int32] = []
        var seen: Set<Int32> = [0, 1, getpid()]
        var level = roots.filter { seen.insert($0).inserted }
        while !level.isEmpty {
            order += level
            level = level.flatMap { (children[$0] ?? []).sorted() }.filter { seen.insert($0).inserted }
        }
        return order.reversed()
    }

    private func running(_ pids: [Int32]) -> [Int32] {
        pids.filter { probe.started($0) != nil }
    }

    private func gone(_ pids: [Int32], within limit: Duration) async -> Bool {
        var waited = Duration.zero
        while !running(pids).isEmpty {
            guard waited < limit else { return false }
            await probe.pause(poll)
            waited += poll
        }
        return true
    }
}

extension ProcessTable {
    /// The state libproc gives a process that exited and waits for its parent to read its status.
    static let zombie: UInt32 = 5

    /// The parent and the start time of a running process. Nil when the PID is free, or holds a zombie.
    static func birth(of pid: Int32) -> (parent: Int32, started: Date)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != zombie else { return nil }
        let started = Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
        return (Int32(bitPattern: info.pbi_ppid), started)
    }
}
