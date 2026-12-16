import Darwin
import Foundation
import HaloKit

/// The process tracker of § Process ownership.
///
/// 1. Every 500 ms, proc_listallpids lists every PID, and the tracker diffs the list.
/// 2. For each new PID only, KERN_PROCARGS2 reads its arguments and environment. A PID caught in its spawn
///    is read again 2 ms later. macOS shows no environment for its own binaries, such as /bin/sh.
/// 3. A process is tracked when `claims` accepts it, else when its parent is tracked, else when launchd adopted it
///    and it shares the process group of a tracked process (decision 9.18). Parents are read before their children.
/// 4. kqueue reports exit with its status, fork and exec for each tracked PID. A fork rescans at once.
/// 5. Every 1 s, libproc lists the listening TCP and UDP ports of each tracked PID. A new PID is checked at once.
///
/// `.new` repeats after an exec, with the new command. The PID stays the key.
public final class DarwinProcessTracker: ProcessTracker {
    /// True for a process that a provider owns. The runtime wires it to each provider's `owner(of:)`.
    /// The sighting it receives has no working folder yet: the tracker reads the folder only for tracked processes.
    public typealias Claim = @Sendable (ProcessSighting) -> Bool

    private let engine: TrackerEngine

    public init(claims: @escaping Claim) {
        engine = TrackerEngine(claims: claims)
    }

    deinit { engine.stop() }

    /// Starts the tracker on the first call. A later stream first receives every tracked process.
    public func sightings() -> AsyncStream<ProcessSighting> {
        engine.subscribe()
    }

    /// Stops the timers and finishes every stream.
    public func stop() {
        engine.stop()
    }
}

/// The tracker's state. Every member runs on `queue`.
private final class TrackerEngine: @unchecked Sendable {
    private struct Tracked {
        var sighting: ProcessSighting
        var ports: [UInt16] = []
        var since: Int
    }

    private static let listEvery = DispatchTimeInterval.milliseconds(500)
    private static let portTicks = 2          // ports every second tick: 1 s
    private static let freshTicks = 2         // a new PID gets its ports checked on each tick for 1 s
    private static let readTries = 6          // a PID that cannot be read yet is read again, 2 ms apart

    private let queue = DispatchQueue(label: "halo.process-tracker")
    private let claims: DarwinProcessTracker.Claim
    private let broadcast = Broadcast<ProcessSighting>()
    private let watch = ProcessWatch()
    private var buffer: [UInt8] = []
    private var known: Set<Int32> = []        // PIDs read, or given up on
    private var unread: [Int32: Int] = [:]    // PIDs not readable yet, with their count of tries
    private var followUp = false              // a quick rescan is due
    private var tracked: [Int32: Tracked] = [:]
    private var groups: Set<Int32> = []       // process groups of tracked processes, kept while members remain
    private var tick = 0
    private var sources: [any DispatchSourceProtocol] = []
    private var stopped = false

    init(claims: @escaping DarwinProcessTracker.Claim) {
        self.claims = claims
    }

    func subscribe() -> AsyncStream<ProcessSighting> {
        queue.sync {
            guard !stopped else { return AsyncStream { $0.finish() } }
            startIfNeeded()
            return broadcast.subscribe(replay: replay())
        }
    }

    func stop() {
        queue.sync {
            stopped = true
            sources.forEach { $0.cancel() }
            sources = []
            broadcast.finish()
        }
    }

    private func startIfNeeded() {
        guard sources.isEmpty, !stopped else { return }
        buffer = [UInt8](repeating: 0, count: ProcArgs.bufferSize())
        let exits = DispatchSource.makeReadSource(fileDescriptor: watch.descriptor, queue: queue)
        exits.setEventHandler { [weak self] in self?.drainWatch() }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.listEvery, leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.onTick() }
        sources = [exits, timer]
        exits.resume()
        timer.resume()
    }

    /// Parents first, so a late stream finds each parent before its children.
    private func replay() -> [ProcessSighting] {
        let entries = Lineage.parentsFirst(tracked.values.map(\.sighting)).compactMap { tracked[$0.pid] }
        return entries.flatMap { entry -> [ProcessSighting] in
            var ports = entry.sighting
            ports.change = .ports(entry.ports)
            return entry.ports.isEmpty ? [entry.sighting] : [entry.sighting, ports]
        }
    }

    private func onTick() {
        tick += 1
        drainWatch()
        rescan()
        checkPorts()
    }

    // MARK: - The PID list

    private func rescan() {
        let now = ProcessTable.allPIDs()
        known.formIntersection(now)
        unread = unread.filter { now.contains($0.key) }
        let fresh = now.subtracting(known)
        guard !fresh.isEmpty else { return }
        groups = groups.filter(ProcessTable.groupExists)
        adopt(fresh)
    }

    private func adopt(_ pids: Set<Int32>) {
        let sightings = pids.sorted().compactMap { firstRead($0) }
        var unclaimed: [ProcessSighting] = []
        for sighting in Lineage.parentsFirst(sightings) {
            if claims(sighting) { track(sighting) } else { unclaimed.append(sighting) }
        }
        let rest = adoptChildren(unclaimed)
        adoptGroupMates(rest)
        if !unread.isEmpty { scheduleFollowUp() }
    }

    /// A process in its fork or spawn cannot be read yet. It is read again soon, so a fork's child is not lost.
    /// After the last try, the tracker takes what it can read, or gives up on the PID, such as a zombie.
    private func firstRead(_ pid: Int32) -> ProcessSighting? {
        let tries = unread[pid, default: 0] + 1
        let last = tries >= Self.readTries
        let sighting = ProcessTable.sighting(of: pid, buffer: &buffer, needsArguments: !last)
        if sighting == nil, !last {
            unread[pid] = tries
            return nil
        }
        unread[pid] = nil
        known.insert(pid)
        return sighting
    }

    private func scheduleFollowUp() {
        guard !followUp else { return }
        followUp = true
        queue.asyncAfter(deadline: .now() + .milliseconds(2)) { [weak self] in
            guard let self, !stopped else { return }
            followUp = false
            rescan()
        }
    }

    /// Tracks each process whose parent chain reaches a tracked process. Returns the others.
    @discardableResult
    private func adoptChildren(_ candidates: [ProcessSighting]) -> [ProcessSighting] {
        var rest = candidates
        while true {
            let isChild = { [tracked] (sighting: ProcessSighting) in tracked[sighting.parent ?? 0] != nil }
            let children = rest.filter(isChild)
            guard !children.isEmpty else { return rest }
            rest.removeAll(where: isChild)
            children.forEach(track)
        }
    }

    /// Tracks each orphan that launchd adopted and that shares the process group of a tracked process,
    /// such as a daemonized child of a shell that exited. Then the orphans' own children.
    private func adoptGroupMates(_ candidates: [ProcessSighting]) {
        let isMate = { [groups] (sighting: ProcessSighting) in
            sighting.parent == 1 && ProcessTable.group(of: sighting.pid).map(groups.contains) == true
        }
        let mates = candidates.filter(isMate)
        guard !mates.isEmpty else { return }
        mates.forEach(track)
        adoptChildren(candidates.filter { !isMate($0) })
    }

    /// Reads the process again after kqueue watches it, so an exec between the first read and the watch is not lost.
    private func track(_ sighting: ProcessSighting) {
        guard tracked[sighting.pid] == nil, watch.add(sighting.pid) else { return }
        let current = trackedSighting(of: sighting.pid) ?? sighting
        tracked[sighting.pid] = Tracked(sighting: current, since: tick)
        if let group = ProcessTable.group(of: sighting.pid) { groups.insert(group) }
        broadcast.yield(current)
    }

    /// A tracked process gets its working folder too.
    private func trackedSighting(of pid: Int32) -> ProcessSighting? {
        var sighting = ProcessTable.sighting(of: pid, buffer: &buffer, needsArguments: false)
        sighting?.folder = ProcessTable.folder(of: pid)
        return sighting
    }

    // MARK: - kqueue

    private func drainWatch() {
        var rescanNow = false
        for change in watch.drain() {
            switch change {
            case let .exited(pid, status): exited(pid, status: status)
            case .forked: rescanNow = true
            case let .execed(pid): execed(pid)
            }
        }
        if rescanNow { rescan() }
    }

    private func exited(_ pid: Int32, status: Int32) {
        guard var entry = tracked.removeValue(forKey: pid) else { return }
        known.remove(pid)
        entry.sighting.change = .exited(status: status)
        broadcast.yield(entry.sighting)
    }

    private func execed(_ pid: Int32) {
        guard tracked[pid] != nil, let sighting = trackedSighting(of: pid) else { return }
        tracked[pid]?.sighting = sighting
        broadcast.yield(sighting)
    }

    // MARK: - Ports

    private func checkPorts() {
        let everyone = tick % Self.portTicks == 0
        for (pid, entry) in tracked where everyone || tick - entry.since < Self.freshTicks {
            let ports = ProcessTable.listeningPorts(of: pid)
            guard ports != entry.ports else { continue }
            tracked[pid]?.ports = ports
            var sighting = entry.sighting
            sighting.change = .ports(ports)
            broadcast.yield(sighting)
        }
    }
}
