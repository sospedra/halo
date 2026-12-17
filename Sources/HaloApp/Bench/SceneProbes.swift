#if HALO_BENCH
import Foundation
import HaloKit
import HaloUI

/// The scene's own budgets: one patch applied to a graph of 300 nodes, and the frames of 5 s of zoom and pan.
@MainActor enum SceneProbes {
    typealias Result = BenchProbe.Result

    /// The options that draw the most: every process, curved names and every caption line, in a motion.
    static func everything(_ motion: LayoutMotion) -> GraphOptions {
        var options = GraphOptions()
        options.motion = motion
        options.curvedNames = true
        options.secondLine = .always
        options.shown.processes = .all
        return options
    }

    /// A scene that draws every node of a synthetic graph, with nothing kept off it by the Sessions settings.
    /// It keeps the motion a new person has, still, unless the probe asks for the lively one.
    static func scene(sessions: Int, motion: LayoutMotion = .still) throws -> (GraphScene, Offscreen, World) {
        let world = SyntheticGraph.world(sessions: sessions)
        var options = GraphOptions()
        options.motion = motion
        options.shown.processes = .all
        let scene = GraphScene(size: GraphProbes.board, looks: ChartLooks())
        scene.options = options
        scene.show(world)
        let offscreen = try Offscreen(scene: scene, scale: 2)
        offscreen.frame(at: 0)
        scene.fit(animated: false)
        return (scene, offscreen, world)
    }

    static func drawn(_ scene: GraphScene, _ world: World) -> Int {
        world.nodes.keys.filter { scene.drawing(of: $0)?.isGone == false }.count
    }

    /// One patch at a time, as a busy day sends them: a tool call on a session, a process that starts under it,
    /// and that process ending. Each sample is the main-thread time to bring the scene in line with one patch.
    /// A frame draws between two patches, outside the timing.
    static func patchApply(_ context: BenchProbe.Context) async throws -> [Result] {
        let (scene, offscreen, world) = try scene(sessions: 15)
        try await settle(scene, offscreen)
        let count = drawn(scene, world)
        var churn = Churn(world: world)
        var samples: [Double] = []
        for step in 0..<3_000 {
            let patch = churn.next(step)
            let start = ContinuousClock.now
            scene.apply(patch)
            scene.catchUp()
            samples.append(Measure.milliseconds(ContinuousClock.now - start))
            offscreen.frame(at: 10 + Double(step) / 120)
        }
        let detail = "\(count) nodes drawn, \(Measure.summary(samples)), tool calls, process starts and ends"
        return [Result(name: "patch-apply", value: Measure.percentile(samples, 0.99), detail: detail)]
    }

    /// Five seconds at 120 frames a second: a pinch in, a pan, a pinch out, a pan, and a rest after each,
    /// so the frames that redraw the names sharp count too. Each sample is one event and the frame after it.
    static func zoomFrames(_ context: BenchProbe.Context) async throws -> [Result] {
        let (scene, offscreen, world) = try scene(sessions: 10)
        try await settle(scene, offscreen)
        let count = drawn(scene, world)
        var samples: [Double] = []
        for frame in 0..<600 {
            let start = ContinuousClock.now
            ZoomScript.event(frame).apply(to: scene)
            offscreen.frame(at: 10 + Double(frame) / 120)
            samples.append(Measure.milliseconds(ContinuousClock.now - start))
        }
        let detail = String(format: "%d nodes drawn at 2x, end zoom %.2f, ", count, scene.pose.zoom) + Measure.summary(samples)
        return [Result(name: "zoom-frames", value: Measure.percentile(samples, 0.99), detail: detail)]
    }

    /// Not a budget: ten patches a second for 20 s on the 300-node graph, with the layout on its own task and a
    /// 120 Hz frame loop, as the window runs, in each motion. Reports the CPU of the process and of the main thread.
    /// The rest is the layout task.
    static func layoutChurn(_ context: BenchProbe.Context) async throws -> [Result] {
        var results: [Result] = []
        for motion in [LayoutMotion.still, .lively] { results.append(try await churn(motion)) }
        return results
    }

    private static func churn(_ motion: LayoutMotion) async throws -> Result {
        let (scene, offscreen, world) = try scene(sessions: 15, motion: motion)
        try await settle(scene, offscreen)
        let loop = FrameLoop(scene: scene, offscreen: offscreen)
        loop.start()
        var churn = Churn(world: world)
        let cpu = (all: Measure.cpuSeconds(), main: Measure.threadSeconds())
        let frames = scene.frameCount
        let start = ContinuousClock.now
        for step in 0..<200 {
            scene.apply(churn.next(step))
            try await Task.sleep(until: start + .milliseconds(100 * (step + 1)), clock: .continuous)
        }
        let seconds = Measure.milliseconds(ContinuousClock.now - start) / 1_000
        let all = (Measure.cpuSeconds() - cpu.all) / seconds * 100
        let main = (Measure.threadSeconds() - cpu.main) / seconds * 100
        loop.stop()
        let detail = String(format: "process %.1f %%, main thread %.1f %%, %d frames in %.0f s, layout asleep at the end: ", all, main, scene.frameCount - frames, seconds)
            + "\(scene.layout.current().asleep)"
        return Result(name: "layout-churn-\(motion.rawValue)", value: all - main, detail: detail)
    }

    /// Frames until the layout rests and the scene asks for none, for 10 s at most.
    private static func settle(_ scene: GraphScene, _ offscreen: Offscreen) async throws {
        var frame = 0
        try await Measure.wait(for: "a settled layout", limit: .seconds(30)) {
            frame += 1
            offscreen.frame(at: Double(frame) / 120)
            return !scene.layout.current().cooling || frame > 1_200
        }
        scene.fit(animated: false)
        offscreen.frame(at: Double(frame + 1) / 120)
    }
}

/// The steps of the zoom probe's gesture, one per frame.
enum ZoomScript {
    case zoom(CGFloat)
    case pan(CGVector)
    case rest

    /// 120 frames each: in, rest and pan, out, rest and pan, in again.
    static func event(_ frame: Int) -> ZoomScript {
        let phase = frame / 120
        let within = frame % 120
        switch phase {
        case 0, 4: return .zoom(1.015)
        case 2: return .zoom(1 / 1.02)
        default: return within < 40 ? .rest : .pan(CGVector(dx: phase == 1 ? 6 : -6, dy: 2))
        }
    }

    @MainActor func apply(to scene: GraphScene) {
        switch self {
        case .zoom(let factor): scene.zoom(by: factor, at: CGPoint(x: 40, y: 30))
        case .pan(let delta): scene.pan(by: delta)
        case .rest: break
        }
    }
}

/// Patches as a busy day makes them, on a synthetic World.
struct Churn {
    private var world: World
    private let sessions: [NodeID]
    private var started: [NodeID] = []

    init(world: World) {
        self.world = world
        sessions = world.nodes.values.filter { $0.kind == .session }.map(\.id).sorted { $0.raw < $1.raw }
    }

    mutating func next(_ step: Int) -> WorldPatch {
        let at = world.at.addingTimeInterval(Double(step + 1) * 0.1)
        let session = sessions[step % sessions.count]
        switch step % 4 {
        case 0, 1: return toolCall(session, step, at)
        case 2: return start(under: session, step, at)
        default: return end(at)
        }
    }

    private mutating func toolCall(_ id: NodeID, _ step: Int, _ at: Date) -> WorldPatch {
        var patch = WorldPatch(at: at)
        guard var node = world.nodes[id] else { return patch }
        node.state = step.isMultiple(of: 2) ? "live.working.tool" : "live.working.thinking"
        node.since = at
        node.facts.tool = ToolCall(id: ToolCallID(raw: "call-\(step)"), tool: "Bash", verb: .run, summary: "swift build --target \(step % 7)")
        node.facts.cost = (node.facts.cost ?? 0) + 0.01
        world.nodes[id] = node
        patch.nodes = [node]
        return patch
    }

    private mutating func start(under owner: NodeID, _ step: Int, _ at: Date) -> WorldPatch {
        var patch = WorldPatch(at: at)
        guard let session = world.nodes[owner] else { return patch }
        var process = Node(
            id: NodeID("\(owner.raw)/churn-\(step)"), kind: .process, provider: session.provider,
            project: session.project, name: "tool-\(step % 9)", state: "running", since: at
        )
        process.owner = owner
        let edge = Edge(from: owner, to: process.id, kind: .owns, last: at)
        world.nodes[process.id] = process
        world.edges[edge.id] = edge
        started.append(process.id)
        patch.nodes = [process]
        patch.edges = [edge]
        return patch
    }

    private mutating func end(_ at: Date) -> WorldPatch {
        var patch = WorldPatch(at: at)
        guard let id = started.first, let node = world.nodes[id], let owner = node.owner else { return patch }
        started.removeFirst()
        let edge = EdgeID(from: owner, to: id, kind: .owns)
        world.nodes[id] = nil
        world.edges[edge] = nil
        patch.removedNodes = [id]
        patch.removedEdges = [edge]
        return patch
    }
}
#endif
