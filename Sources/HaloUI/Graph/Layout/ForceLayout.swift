import Foundation
import HaloKit

/// The layout of the graph. It runs on a background task and writes positions into one contiguous buffer.
/// The scene reads that buffer once per frame, so no frame waits on the layout. In still motion the task
/// places what is new and sleeps. In lively motion ForceSimulation moves the nodes until they rest.
public final class ForceLayout: Sendable {
    private let core = LayoutCore()
    private let task: Task<Void, Never>?

    /// A layout that runs on its own task. With `runsInBackground` false, a test drives it through `settle` and `advance`.
    public init(runsInBackground: Bool = true) {
        guard runsInBackground else {
            task = nil
            return
        }
        let core = core
        task = Task.detached(priority: .userInitiated) { await core.run() }
    }

    deinit {
        task?.cancel()
        core.inbox.close()
    }

    public func load(_ topology: LayoutTopology) { post(.load(topology)) }
    /// What changed since the last load or change. The layout does work for these nodes and links alone.
    public func change(_ change: LayoutChange) { post(.change(change)) }
    public func pin(_ id: NodeID, at point: CGPoint, dragging: Bool) { post(.pin(id, Vector(point.x, point.y), dragging: dragging)) }
    public func free(_ id: NodeID) { post(.free(id)) }
    /// Holds the layout while no window shows the graph, and lets it run again. A held layout runs no tick.
    public func hold(_ held: Bool) { post(.hold(held)) }
    /// Owned things that orbit their working owner, keyed by the owned node. An empty map stops every orbit.
    public func orbit(_ orbits: [NodeID: NodeID]) { post(.orbits(orbits)) }

    /// The latest positions. This never waits on a tick.
    public func current() -> LayoutFrame { core.buffer.read() }

    /// Runs the lively layout until its forces rest and its footprints are clear, or for at most `limit` ticks.
    /// Orbits keep turning after it. The still layout has nothing to run.
    public func settle(limit: Int = 4_000) {
        core.drive { model in
            for _ in 0..<limit where model.settling { model.step() }
        }
    }

    /// Runs a number of ticks, as the background task would in that time.
    public func advance(ticks: Int) {
        core.drive { model in
            for _ in 0..<ticks where model.awake { model.step() }
        }
    }

    public func isPinned(_ id: NodeID) -> Bool { core.isPinned(id) }

    private func post(_ command: LayoutCommand) {
        core.inbox.post(command)
        if task == nil { core.drive { _ in } }
    }
}

/// What the scene asks of the simulation.
enum LayoutCommand {
    case load(LayoutTopology)
    case change(LayoutChange)
    case pin(NodeID, Vector, dragging: Bool)
    case free(NodeID)
    case hold(Bool)
    case orbits([NodeID: NodeID])
}

/// The model, its lock and the buffers it shares with the scene.
final class LayoutCore: @unchecked Sendable {
    let buffer = LayoutBuffer()
    let inbox = LayoutInbox()
    private let model = LayoutModel()
    private let lock = NSLock()

    func isPinned(_ id: NodeID) -> Bool { lock.withLock { model.isPinned(id) } }

    /// Applies the waiting commands, lets `body` drive the model, and publishes the frame.
    func drive(_ body: (LayoutModel) -> Void) {
        lock.withLock {
            for command in inbox.take() { apply(command) }
            body(model)
            buffer.write(model.frame())
        }
    }

    private func apply(_ command: LayoutCommand) {
        switch command {
        case .load(let topology): model.load(topology)
        case .change(let change): model.apply(change)
        case .pin(let id, let point, let dragging): model.pin(id, at: point, dragging: dragging)
        case .free(let id): model.free(id)
        case .hold(let held): model.hold(held)
        case .orbits(let orbits): model.orbit(orbits)
        }
    }

    func run() async {
        let tick = Duration.nanoseconds(Int64(1_000_000_000 / LayoutMetrics.ticksPerSecond))
        while !Task.isCancelled, !inbox.isClosed {
            var awake = false
            drive { model in
                if model.awake { model.step() }
                awake = model.awake
            }
            if awake {
                try? await Task.sleep(for: tick)
            } else {
                await inbox.wait()
            }
        }
    }
}

/// Commands from the scene, and a way for the sleeping task to wait for the next one.
final class LayoutInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [LayoutCommand] = []
    private var waiter: CheckedContinuation<Void, Never>?
    private var closed = false

    var isClosed: Bool { lock.withLock { closed } }

    func post(_ command: LayoutCommand) {
        let waiting = lock.withLock {
            commands.append(command)
            defer { waiter = nil }
            return waiter
        }
        waiting?.resume()
    }

    func take() -> [LayoutCommand] {
        lock.withLock {
            defer { commands = [] }
            return commands
        }
    }

    /// Ends the task's wait for good.
    func close() {
        let waiting = lock.withLock {
            closed = true
            defer { waiter = nil }
            return waiter
        }
        waiting?.resume()
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let ready = lock.withLock {
                guard commands.isEmpty, !closed else { return true }
                waiter = continuation
                return false
            }
            if ready { continuation.resume() }
        }
    }
}
