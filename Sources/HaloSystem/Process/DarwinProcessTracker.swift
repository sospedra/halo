import Darwin
import Foundation
import HaloKit

/// The process tracker of § Process ownership.
///
/// 1. Every 500 ms, proc_listallpids lists every PID, and the tracker diffs the list.
/// 2. For each new PID only, KERN_PROCARGS2 reads its arguments and environment. A PID caught in its spawn
///    is read again 2 ms later. macOS shows no environment for its own binaries, such as /bin/sh.
///    A process the stream shows is read once more, after its exec.
/// 3. A process is tracked when `claims` accepts it, else when its parent is tracked, else when launchd adopted it
///    and it shares the process group of a tracked process (decision 9.18). Parents are read before their children.
/// 4. kqueue reports each fork of a tracked PID, and the tracker reads the new children at once. For a process
///    the stream shows, kqueue also reports its execs and its exit with the status. A process the stream does
///    not show yet leaves without a word: the next PID list misses it.
/// 5. Every 1 s, libproc lists the listening TCP and UDP ports of each tracked PID. A new PID is checked at once.
/// 6. The stream shows a tracked process once it has lived 2 s, or at once when it listens on a port. Its tracked
///    ancestors show first. A process that exits before that is never shown: hooks, status line runs and build
///    tools start several a second, and none of them reaches the core.
///
/// `.new` repeats after an exec, with the new command. The PID stays the key.
/// A process whose parent exited before the stream showed it comes with that parent, followed by the parent's exit.
public final class DarwinProcessTracker: ProcessTracker {
    /// True for a process that a provider owns. The runtime wires it to each provider's `owner(of:)`.
    /// The sighting it receives has no working folder yet: the tracker reads the folder only for tracked processes.
    public typealias Claim = @Sendable (ProcessSighting) -> Bool

    /// How long a process lives before the stream shows it.
    public static let showsAfter: Duration = .seconds(2)

    private let engine: TrackerEngine

    public init(showsAfter delay: Duration = DarwinProcessTracker.showsAfter, claims: @escaping Claim) {
        engine = TrackerEngine(claims: claims, delay: delay)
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
        var started: Date
        /// The stream knows this process.
        var shown = false
        /// The parent that exited before the stream knew either of them, with its status.
        var lost: (parent: Int32, status: Int32)?
    }

    private static let listEvery = DispatchTimeInterval.milliseconds(500)
    private static let portTicks = 2          // ports every second tick: 1 s
    private static let freshTicks = 2         // a new PID gets its ports checked on each tick for 1 s
    private static let readTries = 6          // a PID that cannot be read yet is read again, 2 ms apart
    private static let probeGap: Int32 = 24   // a fork looks for its child until this many PIDs in a row are free
    private static let probeLimit = 2_048     // and never past this many PIDs

    private let queue = DispatchQueue(label: "halo.process-tracker")
    private let claims: DarwinProcessTracker.Claim
    private let delay: TimeInterval
    private let broadcast = Broadcast<ProcessSighting>()
    private let watch = ProcessWatch()
    private var buffer: [UInt8] = []
    private var known: Set<Int32> = []        // PIDs read, or given up on
    private var unread: [Int32: Int] = [:]    // PIDs not readable yet, with their count of tries
    private var followUp = false              // a quick rescan is due
    private var tracked: [Int32: Tracked] = [:]
    private var groups: Set<Int32> = []       // process groups of tracked processes, kept while members remain
    private var newest: Int32 = 0             // the newest PID seen. A fork looks for its child after it
    private var tick = 0
    private var sources: [any DispatchSourceProtocol] = []
    private var stopped = false

    init(claims: @escaping DarwinProcessTracker.Claim, delay: Duration) {
        self.claims = claims
        self.delay = Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18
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

    /// Parents first, so a late stream finds each parent before its children. Only what the stream has shown.
    private func replay() -> [ProcessSighting] {
        let shown = tracked.values.filter(\.shown).map(\.sighting)
        let entries = Lineage.parentsFirst(shown).compactMap { tracked[$0.pid] }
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
        showDue()
    }

    // MARK: - What the stream shows

    /// Shows every tracked process that has lived long enough, parents first.
    private func showDue() {
        let now = Date()
        let due = tracked.values.filter { !$0.shown && now.timeIntervalSince($0.started) >= delay }.map(\.sighting)
        for sighting in Lineage.parentsFirst(due) { show(sighting.pid) }
    }

    /// Shows a process, after its tracked ancestors. A process that is gone by now exits in silence instead,
    /// and that can leave the process below it an orphan, so the entry is read again after the ancestors.
    private func show(_ pid: Int32) {
        guard let first = tracked[pid], !first.shown else { return }
        if first.lost == nil, let parent = first.sighting.parent, parent != pid { show(parent) }
        guard var shown = tracked[pid] else { return }
        guard let sighting = current(pid, shown) else { return exited(pid, status: 0) }
        shown.shown = true
        shown.sighting = sighting
        for sighting in introduction(of: shown) { broadcast.yield(sighting) }
        if shown.lost != nil { shown.sighting.parent = 1 }
        shown.lost = nil
        tracked[pid] = shown
    }

    /// The process as it is now, with its working folder. kqueue reports its exit and its execs from here on,
    /// and the read comes after that, so none is lost. A process that lost its parent keeps the parent the tracker
    /// first saw. Nil when the process is gone, or when another process has taken its PID.
    private func current(_ pid: Int32, _ entry: Tracked) -> ProcessSighting? {
        guard watch.follow(pid), ProcessTable.started(pid) == entry.started, var sighting = reread(pid) else { return nil }
        if entry.lost != nil { sighting.parent = entry.sighting.parent }
        sighting.folder = ProcessTable.folder(of: pid)
        return sighting
    }

    /// What the stream gets about a process it did not know: the process, then its ports.
    private func introduction(of entry: Tracked) -> [ProcessSighting] {
        let first = entry.lost.map { orphan(entry.sighting, $0) } ?? [entry.sighting]
        guard !entry.ports.isEmpty else { return first }
        var ports = entry.sighting
        ports.change = .ports(entry.ports)
        return first + [ports]
    }

    /// An orphan comes under the parent the tracker first saw, so its owner reads as it did then. That parent's
    /// exit follows, and the stream moves the orphan to launchd. When another tracked process has taken the
    /// parent's PID, the orphan comes under launchd directly.
    private func orphan(_ sighting: ProcessSighting, _ lost: (parent: Int32, status: Int32)) -> [ProcessSighting] {
        guard tracked[lost.parent] == nil else {
            var adopted = sighting
            adopted.parent = 1
            return [adopted]
        }
        return [sighting, ProcessSighting(pid: lost.parent, command: "", change: .exited(status: lost.status))]
    }

    // MARK: - The PID list

    /// The whole PID list, on each tick. The groups of tracked processes are checked once a second.
    private func rescan() {
        let now = ProcessTable.allPIDs()
        known.formIntersection(now)
        unread = unread.filter { now.contains($0.key) }
        if tick % Self.portTicks == 0 { groups = groups.filter(ProcessTable.groupExists) }
        for pid in tracked.keys.filter({ !now.contains($0) }).sorted() where tracked[pid]?.shown == false {
            exited(pid, status: 0)
        }
        let fresh = now.subtracting(known)
        noteNewest(among: fresh)
        adopt(fresh)
    }

    /// PIDs go up until they start over. The newest of the new PIDs is the highest one above the newest seen.
    /// When all of them are below it, the PIDs started over, or the first list named an old process.
    private func noteNewest(among fresh: Set<Int32>) {
        newest = fresh.filter { $0 > newest }.max() ?? fresh.max() ?? newest
    }

    /// The children a tracked process just made. A new child is among the first PIDs after the newest one seen,
    /// so those are asked one by one: that costs far less than a list of every process. When none of them is
    /// a child of the process, the kernel lists its children.
    private func newChildren(of parent: Int32) -> Set<Int32> {
        let recent = recentProcesses()
        guard recent.contains(where: { $0.parent == parent }) else { return ProcessTable.children(of: parent).subtracting(known) }
        return Set(recent.filter { tracked[$0.parent] != nil }.map(\.pid))
    }

    /// The processes the tracker has not read, among the PIDs after the newest one seen, each with its parent.
    /// macOS hands out PIDs in order, so the search ends after a run of PIDs that no process has.
    private func recentProcesses() -> [(pid: Int32, parent: Int32)] {
        var found: [(pid: Int32, parent: Int32)] = []
        var last = newest
        for candidate in (newest + 1)...(newest + Int32(Self.probeLimit)) {
            guard candidate - last <= Self.probeGap else { break }
            let isOld = known.contains(candidate)
            let parent = isOld ? nil : ProcessTable.parent(of: candidate)
            if let parent { found.append((candidate, parent)) }
            if isOld || parent != nil { last = candidate }
        }
        newest = last
        return found
    }

    private func adopt(_ pids: Set<Int32>) {
        guard !pids.isEmpty else { return }
        let sightings = pids.sorted().compactMap { firstRead($0) }
        var unclaimed: [ProcessSighting] = []
        for sighting in Lineage.parentsFirst(sightings) {
            if claims(sighting) { track(sighting) } else { unclaimed.append(sighting) }
        }
        let rest = adoptChildren(unclaimed)
        adoptGroupMates(rest)
        showDue()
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
            adopt(Set(unread.keys))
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

    /// kqueue watches the forks of the process from here. The stream shows it later (rule 6), as it is then:
    /// its command after any exec, and its working folder.
    private func track(_ sighting: ProcessSighting) {
        guard tracked[sighting.pid] == nil, watch.add(sighting.pid) else { return }
        let started = ProcessTable.started(sighting.pid) ?? Date()
        tracked[sighting.pid] = Tracked(sighting: sighting, since: tick, started: started)
        if let group = ProcessTable.group(of: sighting.pid) { groups.insert(group) }
    }

    private func reread(_ pid: Int32) -> ProcessSighting? {
        ProcessTable.sighting(of: pid, buffer: &buffer, needsArguments: false)
    }

    // MARK: - kqueue

    private func drainWatch() {
        for change in watch.drain() {
            switch change {
            case let .exited(pid, status): exited(pid, status: status)
            case let .forked(pid): adopt(newChildren(of: pid))
            case let .execed(pid): execed(pid)
            }
        }
    }

    /// A process the stream never showed leaves no trace.
    private func exited(_ pid: Int32, status: Int32) {
        guard var entry = tracked.removeValue(forKey: pid) else { return }
        known.remove(pid)
        orphanChildren(of: pid, status: status)
        guard entry.shown else { return }
        entry.sighting.change = .exited(status: status)
        broadcast.yield(entry.sighting)
    }

    /// launchd adopts the children. A child the stream knows moves there with the exit of its parent.
    /// A child it does not know yet remembers the parent it lost, for when it shows.
    private func orphanChildren(of parent: Int32, status: Int32) {
        for (pid, child) in tracked where child.sighting.parent == parent {
            if child.shown {
                tracked[pid]?.sighting.parent = 1
            } else {
                tracked[pid]?.lost = (parent, status)
            }
        }
    }

    /// Only a process the stream knows reports its execs.
    private func execed(_ pid: Int32) {
        guard let entry = tracked[pid], entry.shown, var sighting = reread(pid) else { return }
        sighting.folder = ProcessTable.folder(of: pid)
        tracked[pid]?.sighting = sighting
        broadcast.yield(sighting)
    }

    // MARK: - Ports

    /// A process that starts to listen shows at once, with its ports.
    private func checkPorts() {
        let everyone = tick % Self.portTicks == 0
        for (pid, entry) in tracked where everyone || tick - entry.since < Self.freshTicks {
            let ports = ProcessTable.listeningPorts(of: pid)
            guard ports != entry.ports else { continue }
            tracked[pid]?.ports = ports
            guard entry.shown else {
                if !ports.isEmpty { show(pid) }
                continue
            }
            var sighting = entry.sighting
            sighting.change = .ports(ports)
            broadcast.yield(sighting)
        }
    }
}
