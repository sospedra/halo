import Foundation
import HaloKit
import HaloRuntime
import XCTest

/// Source control with scripted answers. It counts the calls of each kind.
final class ScriptedSourceControl: SourceControl, @unchecked Sendable {
    private let lock = NSLock()
    private var branches: [String: String] = [:]
    private var reviews: [String: Review] = [:]
    private var calls: [String] = []

    func set(branch: String?, in folder: String) { lock.withLock { branches[folder] = branch } }
    func set(review: Review?, in folder: String) { lock.withLock { reviews[folder] = review } }
    func count(_ kind: String) -> Int { lock.withLock { calls.filter { $0.hasPrefix(kind) }.count } }

    func branch(in folder: String) async -> String? {
        lock.withLock {
            calls.append("branch \(folder)")
            return branches[folder]
        }
    }

    func review(in folder: String) async -> Review? {
        lock.withLock {
            calls.append("review \(folder)")
            return reviews[folder]
        }
    }
}

/// What the readings feed back to the runtime.
final class FedEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [Event] = []

    var all: [Event] { lock.withLock { events } }
    func add(_ event: Event) { lock.withLock { events.append(event) } }

    var readings: [Reading] {
        all.compactMap { if case .measured(let reading) = $0.kind { reading } else { nil } }
    }
}

final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var moment = Date(timeIntervalSince1970: 1_797_440_000)
    var now: Date { lock.withLock { moment } }
    func advance(_ seconds: TimeInterval) { lock.withLock { moment += seconds } }
}

final class ReadingsTests: XCTestCase {
    static let lantern = NodeID("claude-code/session/lantern")
    static let folder = "/Users/dev/code/lantern"

    let source = ScriptedSourceControl()
    let fed = FedEvents()
    let clock = Clock()

    func readings() -> Readings {
        var options = Readings.Options()
        let clock = clock
        options.now = { clock.now }
        let fed = fed
        return Readings(source: source, options: options) { fed.add($0) }
    }

    func session(_ id: NodeID = lantern, state: StatePath = "live.idle", kind: NodeKind = .session) -> Node {
        Node(id: id, kind: kind, provider: ProviderID("claude-code"), project: ProjectID(Self.folder),
             name: "lantern", state: state, since: clock.now)
    }

    func world(_ nodes: [Node], settings: [String: SettingValue] = [:]) -> World {
        var world = World(at: clock.now)
        for node in nodes { world.nodes[node.id] = node }
        world.settings = settings
        return world
    }

    func patch(_ nodes: [Node]) -> WorldPatch {
        var patch = WorldPatch(at: clock.now)
        patch.nodes = nodes
        return patch
    }

    func gitCall(_ id: String, _ command: String) -> ToolCall {
        ToolCall(id: ToolCallID(id), tool: "Bash", verb: .run, summary: command)
    }

    func test_C9_branchRefreshesWhenASessionAppears() async {
        source.set(branch: "main", in: Self.folder)
        let readings = readings()
        await readings.start(from: world([]))

        await readings.observe(patch([session()]))

        XCTAssertEqual(fed.readings.first, .branch("main"))
        XCTAssertEqual(fed.all.first?.provider, ProviderID("system"))
        XCTAssertEqual(fed.all.first?.subject, Self.lantern)
    }

    func test_C9_branchRefreshesWhenTheFolderChanges() async {
        source.set(branch: "main", in: Self.folder)
        source.set(branch: "feat/auth", in: "/Users/dev/code/lantern-auth")
        let readings = readings()
        var node = session()
        node.facts.branch = "main"
        await readings.start(from: world([node]))
        let before = source.count("branch")

        node.facts.folder = "/Users/dev/code/lantern-auth"
        await readings.observe(patch([node]))

        XCTAssertEqual(source.count("branch"), before + 1)
        XCTAssertEqual(fed.readings.filter { if case .branch = $0 { true } else { false } }, [.branch("feat/auth")])
    }

    func test_C9_branchRefreshesAfterAGitRunCallEnds() async {
        source.set(branch: "main", in: Self.folder)
        let readings = readings()
        var node = session(state: "live.working.tool")
        node.facts.branch = "main"
        await readings.start(from: world([node]))

        node.inFlight = [gitCall("t1", "git checkout -b fix/ring")]
        await readings.observe(patch([node]))
        source.set(branch: "fix/ring", in: Self.folder)
        node.inFlight = []
        await readings.observe(patch([node]))
        node.inFlight = [gitCall("t2", "npm test")]
        await readings.observe(patch([node]))
        node.inFlight = []
        await readings.observe(patch([node]))

        XCTAssertEqual(source.count("branch"), 2, "once at start, once after the git call")
        XCTAssertEqual(fed.readings.filter { if case .branch = $0 { true } else { false } }, [.branch("fix/ring")])
    }

    func test_C9_subagentGitCallRefreshesItsSession() async {
        source.set(branch: "main", in: Self.folder)
        let readings = readings()
        var agent = session(NodeID("claude-code/subagent/a1"), state: "live.working.tool", kind: .subagent)
        agent.owner = Self.lantern
        agent.inFlight = [gitCall("t1", "git switch release")]
        await readings.start(from: world([session(), agent]))
        source.set(branch: "release", in: Self.folder)

        agent.inFlight = []
        await readings.observe(patch([agent]))

        XCTAssertEqual(fed.all.last?.subject, Self.lantern)
        XCTAssertEqual(fed.readings.last, .branch("release"))
    }

    func test_C9_sameBranchSendsNothing() async {
        source.set(branch: "main", in: Self.folder)
        let readings = readings()
        var node = session()
        node.facts.branch = "main"

        await readings.start(from: world([node]))
        await readings.observe(patch([session(NodeID("claude-code/session/other"))]))

        XCTAssertEqual(fed.readings.filter { if case .branch = $0 { true } else { false } }.count, 1, "only the new session")
    }

    func test_C9_reviewAtMostOncePerMinutePerLiveSession() async {
        source.set(review: Review(number: 812, checks: .pending), in: Self.folder)
        let readings = readings()
        let dormant = session(NodeID("claude-code/session/old"), state: "dormant")
        await readings.start(from: world([session(), dormant]))
        XCTAssertEqual(source.count("review"), 1)

        clock.advance(30)
        await readings.reviewDue()
        XCTAssertEqual(source.count("review"), 1)

        source.set(review: Review(number: 812, checks: .passed), in: Self.folder)
        clock.advance(30)
        await readings.reviewDue()
        XCTAssertEqual(source.count("review"), 2)
        XCTAssertEqual(fed.readings.filter { if case .review = $0 { true } else { false } }, [
            .review(Review(number: 812, checks: .pending)), .review(Review(number: 812, checks: .passed)),
        ])
    }

    func test_C9_noReviewWhileTheSettingIsOff() async {
        let readings = readings()
        await readings.start(from: world([session()], settings: [Readings.reviewSetting: .bool(false)]))
        clock.advance(120)
        await readings.reviewDue()
        XCTAssertEqual(source.count("review"), 0)

        var on = WorldPatch(at: clock.now)
        on.settings = [Readings.reviewSetting: .bool(true)]
        await readings.observe(on)
        await readings.reviewDue()
        XCTAssertEqual(source.count("review"), 1)
    }

    /// R15: the branch and the checks land in the node's facts, where the third caption line reads them.
    func test_R15_branchAndChecksReachTheNode() async {
        source.set(branch: "feat/lcp-budget", in: Self.folder)
        source.set(review: Review(number: 812, checks: .passed), in: Self.folder)
        let readings = readings()
        var world = world([session()])

        await readings.start(from: world)
        for event in fed.all { world = reduce(world, event).0 }

        XCTAssertEqual(world.nodes[Self.lantern]?.facts.branch, "feat/lcp-budget")
        XCTAssertEqual(world.nodes[Self.lantern]?.facts.review, Review(number: 812, checks: .passed))
    }
}
