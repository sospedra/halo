import Foundation
import HaloKit

/// C9: the runtime's two SourceControl refreshes. It watches the World's patches and feeds each answer back
/// as a measured event from provider "system".
///
/// 1. Branch: when a session appears, when its folder changes, and after a run call that starts with git ends.
/// 2. Review: at most once per 60 s per live session, while the setting is on. Without gh, Git answers nil.
///
/// A refresh that finds the value the World already holds sends nothing.
public actor Readings {
    public struct Options: Sendable {
        public var reviewEvery: TimeInterval = 60
        public var now: @Sendable () -> Date = Date.init
        public var newID: @Sendable () -> String = { UUID().uuidString }

        public init() {}
    }

    /// Pull request checks through gh. Absent means on.
    public static let reviewSetting = "sessions.pullRequestChecks"
    public static let provider = ProviderID("system")

    static let liveLooks: Set<NodeLook> = [.thinking, .tool, .needsYou, .idle, .sleeping]

    private let source: any SourceControl
    private let options: Options
    private let feed: @Sendable (Event) async -> Void
    private let looks = ChartLooks()
    private var nodes: [NodeID: Node] = [:]
    private var reviewsOn = true
    private var gitCalls: [NodeID: Set<ToolCallID>] = [:]
    private var reviewed: [NodeID: Date] = [:]

    public init(source: any SourceControl, options: Options = Options(), feed: @escaping @Sendable (Event) async -> Void) {
        self.source = source
        self.options = options
        self.feed = feed
    }

    /// Runs on the World and its patches. Subscribe to the patches before reading the World, so none is lost.
    public func run(world: World, patches: AsyncStream<WorldPatch>) async {
        await start(from: world)
        let every = options.reviewEvery
        let rounds = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(every))
                await self?.reviewDue()
            }
        }
        for await patch in patches { await observe(patch) }
        rounds.cancel()
    }

    /// Takes the World as it stands. Every live session gets its branch and, when due, its review.
    public func start(from world: World) async {
        nodes = world.nodes
        reviewsOn = Self.reviewsOn(world.settings[Self.reviewSetting])
        for node in world.nodes.values { gitCalls[node.id] = Self.gitCalls(in: node) }
        for id in nodes.keys.sorted(by: { $0.raw < $1.raw }) where isLiveSession(id) { await refreshBranch(id) }
        await reviewDue()
    }

    /// One patch: a setting, then the nodes that appeared, changed folder or ended a git call.
    public func observe(_ patch: WorldPatch) async {
        if let value = patch.settings[Self.reviewSetting] { reviewsOn = Self.reviewsOn(value) }
        for id in patch.removedNodes { forget(id) }
        for node in patch.nodes {
            let before = nodes[node.id]
            nodes[node.id] = node
            for session in branchTriggers(node, before: before) { await refreshBranch(session) }
        }
    }

    /// The review of every live session whose last review is `reviewEvery` old or more.
    public func reviewDue() async {
        guard reviewsOn else { return }
        let now = options.now()
        let due = nodes.keys.filter { id in
            isLiveSession(id) && reviewed[id].map { now.timeIntervalSince($0) >= options.reviewEvery } ?? true
        }
        for id in due.sorted(by: { $0.raw < $1.raw }) { await refreshReview(id, at: now) }
    }

    // MARK: - Triggers

    /// The sessions whose branch this change asks for. A subagent's git call refreshes its session.
    private func branchTriggers(_ node: Node, before: Node?) -> [NodeID] {
        let ended = endedGitCall(node)
        if node.kind == .subagent {
            guard ended, let owner = node.owner, isLiveSession(owner) else { return [] }
            return [owner]
        }
        let appeared = before.map { !isLive($0) && isLive(node) } ?? true
        let moved = before.map { $0.facts.folder != node.facts.folder } ?? false
        guard isLiveSession(node.id), ended || appeared || moved else { return [] }
        return [node.id]
    }

    /// True when a run call that starts with git was in flight and is no longer.
    private func endedGitCall(_ node: Node) -> Bool {
        let open = Self.gitCalls(in: node)
        let ended = !(gitCalls[node.id] ?? []).subtracting(open).isEmpty
        gitCalls[node.id] = open
        return ended
    }

    static func gitCalls(in node: Node) -> Set<ToolCallID> {
        Set(node.inFlight.filter { $0.verb == .run && isGit($0.summary) }.map(\.id))
    }

    static func isGit(_ command: String) -> Bool {
        let text = command.trimmingCharacters(in: .whitespaces)
        return text == "git" || text.hasPrefix("git ")
    }

    static func reviewsOn(_ value: SettingValue?) -> Bool {
        value != .bool(false)
    }

    private func forget(_ id: NodeID) {
        nodes[id] = nil
        gitCalls[id] = nil
        reviewed[id] = nil
    }

    private func isLive(_ node: Node) -> Bool {
        Self.liveLooks.contains(looks.look(of: node))
    }

    /// A session or teammate whose chart stands in a live state.
    private func isLiveSession(_ id: NodeID) -> Bool {
        guard let node = nodes[id], node.kind == .session || node.kind == .teammate else { return false }
        return isLive(node)
    }

    // MARK: - Refreshes

    private func folder(of node: Node) -> String {
        node.facts.folder ?? node.project.raw
    }

    private func refreshBranch(_ id: NodeID) async {
        guard let node = nodes[id] else { return }
        let branch = await source.branch(in: folder(of: node))
        guard nodes[id]?.facts.branch != branch else { return }
        nodes[id]?.facts.branch = branch
        await send(.branch(branch), about: id)
    }

    private func refreshReview(_ id: NodeID, at now: Date) async {
        guard let node = nodes[id] else { return }
        reviewed[id] = now
        let review = await source.review(in: folder(of: node))
        guard nodes[id] != nil, nodes[id]?.facts.review != review else { return }
        nodes[id]?.facts.review = review
        await send(.review(review), about: id)
    }

    private func send(_ reading: Reading, about id: NodeID) async {
        let name = if case .branch = reading { "branch" } else { "review" }
        let event = Event(id: EventID("system/\(name)/\(options.newID())"), at: options.now(), provider: Self.provider,
                          subject: id, kind: .measured(reading))
        await feed(event)
    }
}
