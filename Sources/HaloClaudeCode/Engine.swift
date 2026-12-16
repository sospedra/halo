import Foundation
import HaloKit

/// A hook as the server received it.
struct Delivery: Sendable {
    let raw: Data
    let at: Date
    let route: HookRoute
    let hold: Hold?
}

/// One input to the provider's single loop. Every source yields into the same inbox, so arrival order holds.
enum Input: Sendable {
    case hook(Delivery)
    case link(LinkFacts, at: Date)
}

/// State the running loop shares with the provider's synchronous calls.
final class Shared: Sendable {
    let holds = HoldBook()
    let owners = Locked(OwnerIndex())
    let link = Locked(LinkFacts())
    let port = Locked<UInt16?>(nil)
    let inbox = Locked<AsyncStream<Input>.Continuation?>(nil)
}

/// What the loop keeps between inputs.
struct Loop: Sendable {
    var ledger = Ledger()
    var link: LinkFacts?
}

/// Runs the sources, folds every input over the ledger through the mapping table, and sends the events out in order.
final class Engine: Sendable {
    let options: ClaudeCodeOptions
    let shared: Shared
    private let inbox: AsyncStream<Input>
    let feed: AsyncStream<Input>.Continuation

    init(options: ClaudeCodeOptions, shared: Shared) {
        self.options = options
        self.shared = shared
        (inbox, feed) = AsyncStream.makeStream(of: Input.self)
    }

    func run(into output: AsyncStream<Event>.Continuation) async {
        shared.inbox.write { $0 = feed }
        let server = await openServer()
        refreshLink()
        var loop = Loop()
        for await input in inbox {
            for event in step(input, &loop) { output.yield(event) }
        }
        shared.holds.passAll()
        await server?.stop()
        shared.port.write { $0 = nil }
        output.finish()
    }

    private func openServer() async -> HookServer? {
        let router = HookRouter(token: options.token, inbox: feed, now: options.now)
        guard let server = try? HookServer(port: options.port, router: router, holdLimit: options.holdLimit),
              let port = await server.start() else { return nil }
        shared.port.write { $0 = port }
        return server
    }

    func refreshLink() {
        let bound = shared.port.read { $0 }
        let port = options.port == 0 ? bound ?? 0 : options.port
        let facts = LinkFacts.read(options.paths, port: port, token: options.token, bound: bound != nil)
        feed.yield(.link(facts, at: options.now()))
    }

    func step(_ input: Input, _ loop: inout Loop) -> [Event] {
        switch input {
        case .hook(let delivery): take(delivery, &loop.ledger)
        case .link(let facts, let at): take(facts, at: at, &loop)
        }
    }

    // MARK: - Hooks

    private func take(_ delivery: Delivery, _ ledger: inout Ledger) -> [Event] {
        guard var hook = Hook(raw: delivery.raw, at: delivery.at, route: delivery.route) else {
            delivery.hold?.answer(.pass)
            return []
        }
        hook.firstUUID = TranscriptHead.firstUUID(forCopy: hook)
        let draft = Mapping.map(hook, &ledger)
        for id in draft.released { shared.holds.answer(id, .pass) }
        keep(delivery.hold, for: draft.held)
        if let session = hook.session { publish(session, ledger) }
        return draft.events
    }

    /// Holds the connection under its permission id, or passes it when the mapping holds nothing.
    private func keep(_ hold: Hold?, for id: PermissionID?) {
        guard let hold else { return }
        guard let id else { return hold.answer(.pass) }
        shared.holds.bind(id, hold)
        let holds = shared.holds
        let limit = options.holdLimit
        Task {
            try? await Task.sleep(for: limit)
            holds.expire(id, hold)
        }
    }

    /// Copies what `owner(of:)` and `transcript(_:_:)` need about one session into the shared index.
    func publish(_ session: String, _ ledger: Ledger) {
        guard let record = ledger.sessions[session] else { return }
        let agents = ledger.agents.filter { $0.value.session == session }
        let commands = record.openCalls.filter { !$0.agent.isEmpty && $0.tool == "Bash" }
            .compactMap { call in call.input.text("command").map { (call.agent, $0) } }
        shared.owners.write { index in
            if let pid = record.launch.pid { index.pids[pid] = session }
            if let socket = record.launch.socket { index.sockets[socket] = session }
            if let path = record.transcript { index.transcripts[session] = path }
            for (agent, entry) in agents {
                index.agentSessions[agent] = session
                if let path = entry.transcript { index.transcripts[agent] = path }
            }
            index.agentCommands[session] = Dictionary(commands, uniquingKeysWith: { $1 })
        }
    }

    // MARK: - Link

    private func take(_ facts: LinkFacts, at: Date, _ loop: inout Loop) -> [Event] {
        shared.link.write { $0 = facts }
        defer { loop.link = facts }
        return Mapping.link(facts, after: loop.link, at: at)
    }
}
