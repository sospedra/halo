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
    case transcript(TranscriptBatch)
    case sockets(SocketChange)
    case roster([RosterEntry], at: Date)
    case link(LinkFacts, at: Date)
    case caughtUp(at: Date)
    case status(Data, at: Date)          // POST /t/<token>, the status line tap (C8)
    case decided(PermissionID, at: Date) // Halo's answer reached a held request
}

/// State the running loop shares with the provider's synchronous calls.
final class Shared: Sendable {
    let holds = HoldBook()
    let owners = Locked(OwnerIndex())
    let link = Locked(LinkFacts())
    let port = Locked<UInt16?>(nil)
    let inbox = Locked<AsyncStream<Input>.Continuation?>(nil)
    let sources = Locked<Sources?>(nil)
    let lastHook = Locked<Date?>(nil)        // when the newest hook arrived
    let activity = Locked<Date?>(nil)        // the newest line a live session wrote to its transcript
}

/// What the loop keeps between inputs.
struct Loop: Sendable {
    var ledger = Ledger()
    var link: LinkFacts?
    var fallbacks = ReadingFallbacks()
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

    /// The loop runs from the start, so the first scan streams its events while it reads (decision 9.20).
    func run(into output: AsyncStream<Event>.Continuation) async {
        let signals = Signals(settings: { [weak self] in self?.refreshLink() }, roster: { [weak self] in self?.readRoster() })
        let sources = Sources(options: options, feed: feed, signals: signals)
        shared.inbox.write { $0 = feed }
        shared.sources.write { $0 = sources }
        let boot = Task { await self.boot(sources) }
        var loop = Loop()
        for await input in inbox {
            let events = step(input, &loop)
            for event in loop.fallbacks.pass(events) { output.yield(event) }
        }
        sources.cancelScan()
        boot.cancel()
        let server = await boot.value
        shared.holds.passAll()
        await sources.stop()
        await server?.stop()
        shared.port.write { $0 = nil }
        shared.sources.write { $0 = nil }
        output.finish()
    }

    /// The boot order of § Storage and restart, with the hook server first: a scan of a long transcript must not
    /// leave hooks failing open. Then catch up on sockets and transcripts, newest first, read the roster,
    /// report the first scan done and watch every source.
    private func boot(_ sources: Sources) async -> HookServer? {
        let server = await openServer()
        refreshLink()
        await sources.catchUp()
        if let entries = await rosterEntries() { feed.yield(.roster(entries, at: options.now())) }
        guard !Task.isCancelled else { return server }
        feed.yield(.caughtUp(at: options.now()))
        sources.start()
        return server
    }

    /// Runs `claude agents --json --all` off the loop and hands its entries to the loop.
    func readRoster() {
        let feed = feed
        let now = options.now
        Task {
            guard let entries = await rosterEntries() else { return }
            feed.yield(.roster(entries, at: now()))
        }
    }

    private func rosterEntries() async -> [RosterEntry]? {
        guard let binary = options.paths.binary, let data = await options.roster(binary) else { return nil }
        return RosterEntry.entries(data)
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
        let facts = LinkFacts.read(options.paths, HookAddress(port: port, token: options.token), bound: bound != nil)
        feed.yield(.link(facts, at: options.now()))
    }

    func step(_ input: Input, _ loop: inout Loop) -> [Event] {
        switch input {
        case .hook(let delivery): take(delivery, &loop.ledger)
        case .transcript(let batch): note(batch, Mapping.transcript(batch, &loop.ledger), loop.ledger)
        case .sockets(let change): settle(Mapping.sockets(change, &loop.ledger), loop.ledger)
        case .roster(let entries, let at): settle(Mapping.roster(entries, at: at, &loop.ledger), loop.ledger)
        case .link(let facts, let at): take(facts, at: at, &loop)
        case .caughtUp(let at): Mapping.caughtUp(at: at)
        case .status(let raw, let at): StatusTap.events(raw, at: at)
        case .decided(let id, let at): Mapping.decided(id, at: at, &loop.ledger)
        }
    }

    /// A live read is activity the hooks should have reported too. The recent hook check compares the two.
    private func note(_ batch: TranscriptBatch, _ drafts: [Draft], _ ledger: Ledger) -> [Event] {
        if batch.live, let newest = batch.lines.compactMap(\.at).max() {
            shared.activity.write { $0 = max($0 ?? newest, newest) }
        }
        return settle(drafts, ledger)
    }

    /// Passes the requests the drafts released, and shares what the drafts' sessions now know.
    private func settle(_ drafts: [Draft], _ ledger: Ledger) -> [Event] {
        for id in drafts.flatMap(\.released) { shared.holds.answer(id, .pass) }
        let sessions = Set(drafts.flatMap(\.events).compactMap { Nodes.sessionID(of: $0.subject) })
        for session in sessions { publish(session, ledger) }
        return drafts.flatMap(\.events)
    }

    // MARK: - Hooks

    private func take(_ delivery: Delivery, _ ledger: inout Ledger) -> [Event] {
        guard var hook = Hook(raw: delivery.raw, at: delivery.at, route: delivery.route) else {
            delivery.hold?.answer(.pass)
            return []
        }
        shared.lastHook.write { $0 = delivery.at }
        hook.firstUUID = TranscriptHead.firstUUID(forCopy: hook)
        let draft = Mapping.map(hook, &ledger)
        SuggestionBook.shared.note(draft.events)
        keep(delivery.hold, for: draft.held)
        if let pid = hook.launch?.pid { shared.sources.read { $0 }?.watch(pid: pid) }
        guard let session = hook.session else { return settle([draft], ledger) }
        publish(session, ledger)
        return settle([draft], ledger)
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
        shared.owners.write { $0.update(session, from: ledger) }
    }

    // MARK: - Link

    private func take(_ facts: LinkFacts, at: Date, _ loop: inout Loop) -> [Event] {
        shared.link.write { $0 = facts }
        defer { loop.link = facts }
        return Mapping.link(facts, after: loop.link, at: at)
    }
}
