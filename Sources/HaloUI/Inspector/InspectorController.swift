import AppKit
import HaloKit
import SwiftUI

/// What the footer actions ask of the Mac. Tests swap it, so no test opens Finder or a browser.
public struct InspectorSystem: Sendable {
    public var reveal: @MainActor @Sendable (String) -> Void
    public var open: @MainActor @Sendable (String) -> Void
    public var openURL: @MainActor @Sendable (URL) -> Void

    public init(
        reveal: @escaping @MainActor @Sendable (String) -> Void,
        open: @escaping @MainActor @Sendable (String) -> Void,
        openURL: @escaping @MainActor @Sendable (URL) -> Void
    ) {
        self.reveal = reveal
        self.open = open
        self.openURL = openURL
    }

    public static let live = InspectorSystem(
        reveal: { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: $0)]) },
        open: { NSWorkspace.shared.open(URL(filePath: $0)) },
        openURL: { NSWorkspace.shared.open($0) }
    )
}

/// A message the composer sent, kept so its bubble can show the text and Retry can send it again.
public struct SentMessage: Sendable, Equatable {
    public let text: String
    public let intent: Intent
}

/// The inspector of one window: the node it shows, back and forward, tabs, the composers and what the hub
/// answered. Every domain fact comes from the hub. Every change goes back to it as an intent.
@MainActor @Observable
public final class InspectorController {
    public private(set) var world: World
    public private(set) var navigation = InspectorNavigation()
    public private(set) var width = InspectorMetrics.width
    public private(set) var composing = false
    public private(set) var composers: [NodeID: Composer] = [:]
    /// Transcript rows per node, oldest first.
    public private(set) var transcripts: [NodeID: [TranscriptItem]] = [:]
    /// Events of the last 24 hours per node, for the Activity, Files, Tools, Calls and Changes tabs.
    public private(set) var events: [NodeID: [Event]] = [:]
    /// Messages sent from this window, by the hash the Chat send chart stores.
    public private(set) var sent: [String: SentMessage] = [:]
    /// The last answer the hub refused, shown once under the composer.
    public private(set) var notice: String?
    /// The last session inspected in this window, where Reference in chat puts a reference.
    public private(set) var chatTarget: NodeID?
    /// The Show steps switch of the Chat header: thinking and tool rows show. One choice per window, off at launch.
    public private(set) var showsSteps = false
    /// The inspector of a replay shows the past: its Chat tab has no send bubbles and no composer.
    public let readOnly: Bool

    @ObservationIgnored let hub: any Hub
    @ObservationIgnored let system: InspectorSystem
    @ObservationIgnored let fileSize: (String) -> Int?
    @ObservationIgnored let surface = SurfaceID("window")
    @ObservationIgnored private var work: [Task<Void, Never>] = []
    @ObservationIgnored private var lastSend: Task<Void, Never>?
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private var stale: Set<String> = []
    /// The nodes whose transcript is read back to its first row.
    @ObservationIgnored private var readToStart: Set<NodeID> = []

    public init(
        hub: any Hub, world: World = World(at: .distantPast), system: InspectorSystem = .live,
        fileSize: @escaping (String) -> Int? = PageText.fileSize, readOnly: Bool = false
    ) {
        self.hub = hub
        self.world = world
        self.system = system
        self.fileSize = fileSize
        self.readOnly = readOnly
    }

    // MARK: - What the panel reads

    public var current: NodeID? { navigation.current }
    public var isOpen: Bool { navigation.isOpen && page != nil }
    public var page: InspectorPage? { current.flatMap { InspectorPage.build($0, in: world, fileSize: fileSize) } }

    public var tab: InspectorTab? {
        guard let current, let node = world.nodes[current] else { return nil }
        return navigation.tab(of: current, kind: node.kind)
    }

    public func composer(of node: NodeID) -> Composer { composers[node] ?? Composer() }

    /// The transcript rows the Chat and Transcript tabs draw, oldest first: the messages, and the steps when they show.
    public func rows(of node: NodeID) -> [TranscriptItem] {
        ChatRows.shown(transcripts[node] ?? [], steps: showsSteps)
    }

    /// The shown page has a composer, and the inspector may send from it.
    public var canCompose: Bool { !readOnly && page?.hasComposer == true }

    /// The messages to a node that the hub has not confirmed, newest last. A refused one carries its reason.
    public func pendingSends(of node: NodeID) -> [ChatSend] {
        world.sends.values.filter { $0.node == node && sent[$0.hash] != nil }.sorted { $0.since < $1.since }
    }

    // MARK: - The World

    /// Reads the World, then applies every patch until the hub's stream ends.
    public func run() async {
        world = await hub.world()
        for await patch in hub.patches() { apply(patch) }
    }

    public func apply(_ patch: WorldPatch) {
        world = world.applying(patch)
        for send in patch.sends { world.sends[send.id] = send }
        for id in patch.removedSends { world.sends[id] = nil }
        for id in patch.removedNodes { navigation.forget(id) }
        guard let current, navigation.isOpen, patch.touchedNodes.contains(current) else { return }
        load(current)
    }

    // MARK: - Navigation

    public func open(_ node: NodeID, tab: InspectorTab? = nil) {
        guard let found = world.nodes[node] else { return }
        navigation.visit(node)
        if let tab { navigation.select(tab, on: node) }
        if InspectorKeys.chats(found.kind) { chatTarget = node }
        composing = false
        notice = nil
        load(node)
        readAhead(node)
    }

    public func close() {
        navigation.close()
        composing = false
    }

    /// K18: hides the panel, or shows it on the focused node, or on the last node.
    public func toggle(_ focused: NodeID?) {
        if isOpen { return close() }
        if let focused, world.nodes[focused] != nil { return open(focused) }
        if navigation.reopen(), let current { load(current) }
    }

    public func goBack() {
        navigation.back()
        if let current { load(current) }
    }

    public func goForward() {
        navigation.forward()
        if let current { load(current) }
    }

    public func select(_ tab: InspectorTab) {
        guard let current else { return }
        navigation.select(tab, on: current)
        load(current)
    }

    /// The Show steps switch. With steps hidden the rows read may hold too few messages, so more are read.
    public func setShowsSteps(_ on: Bool) {
        guard on != showsSteps else { return }
        showsSteps = on
        if let current { fill(current) }
    }

    /// A drag on the resize edge. The width stays in 360 to 640 pt.
    public func resize(to width: CGFloat) {
        self.width = InspectorMetrics.clamp(width)
    }

    // MARK: - Keys

    /// K12, K13, K14, K17 and K18. True when the inspector used the key.
    @discardableResult
    public func handle(_ key: String, focused: NodeID?) -> Bool {
        let node = focused.flatMap { world.nodes[$0] }
        let context = InspectorKeyContext(
            focused: node?.id, focusedKind: node?.kind, focusedOwner: node?.owner, isOpen: isOpen, composing: composing
        )
        guard let action = InspectorKeys.action(for: key, context) else { return false }
        switch action {
        case .reply(let id): reply(id)
        case .reference(let id): reference(id)
        case .focusTerminal(let id): send(.focusTerminal(id))
        case .open(let id): open(id)
        case .toggle(let id): toggle(id)
        }
        return true
    }

    // MARK: - Composer

    /// K12: opens the session's Chat tab with the keyboard in the composer.
    public func reply(_ node: NodeID) {
        open(node, tab: .chat)
        composing = !readOnly
    }

    public func setComposing(_ on: Bool) {
        composing = on && canCompose
    }

    public func edit(_ text: String) {
        guard let current else { return }
        composers[current, default: Composer()].edit(text)
    }

    public func pick(_ candidate: MentionCandidate) {
        guard let current else { return }
        composers[current, default: Composer()].pick(candidate)
    }

    /// ⌥-click, @ on a focused node, and Reference in chat: a reference in the composer of the session shown,
    /// else of the last session inspected, which opens.
    public func reference(_ node: NodeID) {
        let target = page?.hasComposer == true ? current : chatTarget
        guard !readOnly, let target, target != node || world.nodes[node]?.kind == .artifact else { return }
        composers[target, default: Composer()].reference(node, in: world)
        if target != current { open(target, tab: .chat) }
        composing = true
    }

    /// ↩ in the composer: send, or resume a dormant session (chart 11).
    public func send() {
        guard let current, let intent = composer(of: current).intent(to: current, in: world) else { return }
        let text = composer(of: current).text.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .send(_, let body, let mentions) = intent {
            sent[Chat.hash(Chat.expand(body, mentions: mentions, in: world))] = SentMessage(text: text, intent: intent)
        }
        composers[current] = Composer()
        send(intent)
    }

    /// Retry on a refused bubble: the same text again, which the Chat send chart takes back to sending.
    public func retry(_ message: ChatSend) {
        guard let original = sent[message.hash] else { return }
        send(original.intent)
    }

    public func rename(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let current, !trimmed.isEmpty, trimmed != world.nodes[current]?.name else { return }
        send(.rename(current, trimmed))
    }

    // MARK: - Actions

    public func perform(_ action: InspectorAction) {
        switch action {
        case .revealInFinder(let path): system.reveal(path)
        case .open(let path): system.open(path)
        case .openURL(let url): system.openURL(url)
        case .focusTerminal(let node): send(.focusTerminal(node))
        case .reply(let node): reply(node)
        case .resume(let node): send(.resume(node, prompt: nil))
        case .inspect(let node): open(node)
        case .referenceInChat(let node): reference(node)
        }
    }

    /// Sends an intent to the hub, after the ones sent before it. A refusal shows as the notice.
    public func send(_ intent: Intent) {
        let hub = hub
        let surface = surface
        let previous = lastSend
        let task = Task { [weak self] in
            await previous?.value
            let result = await hub.send(intent, from: surface)
            guard case .refused(let reason) = result else { return }
            self?.notice = reason
        }
        lastSend = task
        track(task)
    }

    /// Waits for every hub call the controller started. Tests use it in place of a clock.
    public func settle() async {
        while !work.isEmpty {
            let pending = work
            work.removeAll()
            for task in pending { await task.value }
        }
    }

    // MARK: - Loading

    /// Reads what the shown tab needs: the transcript for Chat and Transcript, events for the others.
    func load(_ node: NodeID) {
        guard let kind = world.nodes[node]?.kind else { return }
        let tab = navigation.tab(of: node, kind: kind)
        switch tab {
        case .chat, .transcript: readTranscript(node)
        case .preview, .overview, .usage: return
        default: refresh("events:" + node.raw) { [weak self] in await self?.loadEvents(node, kind) }
        }
    }

    private func readTranscript(_ node: NodeID) {
        refresh(Self.transcriptKey(node)) { [weak self] in await self?.loadTranscript(node) }
    }

    private static func transcriptKey(_ node: NodeID) -> String { "transcript:" + node.raw }

    /// Reads the newest rows of a node that has a Chat or Transcript tab while another tab shows, so a click
    /// on that tab finds its rows read. When that tab shows, its own read is under way, and one read is enough.
    private func readAhead(_ node: NodeID) {
        guard let kind = world.nodes[node]?.kind, transcripts[node] == nil, !loading.contains(Self.transcriptKey(node)) else { return }
        let tabs = InspectorTab.tabs(for: kind)
        guard tabs.contains(.chat) || tabs.contains(.transcript) else { return }
        readTranscript(node)
    }

    /// The newest page, merged with the older rows already read. Then older pages, until the chat has rows to show.
    func loadTranscript(_ node: NodeID) async {
        guard let page = try? await hub.transcript(node, Page(limit: InspectorMetrics.transcriptPage)) else { return }
        let fresh = Array(page.reversed())
        let ids = Set(fresh.map(\.id))
        let start = fresh.first?.at ?? .distantFuture
        let older = (transcripts[node] ?? []).filter { !ids.contains($0.id) && $0.at <= start }
        if older + fresh != transcripts[node] { transcripts[node] = older + fresh }
        fill(node)
    }

    /// Reads older pages when the rows read hold fewer rows to show than the chat opens with.
    private func fill(_ node: NodeID) {
        guard rows(of: node).count < InspectorMetrics.transcriptFill else { return }
        loadOlder(node)
    }

    /// The pages before the oldest row read, when the list scrolls to its top or shows too few rows.
    public func loadOlder(_ node: NodeID) {
        guard transcripts[node]?.isEmpty == false, !readToStart.contains(node) else { return }
        refresh("older:" + node.raw) { [weak self] in await self?.readOlder(node) }
    }

    /// Reads back until the chat gains enough rows to show, the transcript starts, or the read's page limit.
    /// A busy turn can hold hundreds of steps and no message, so one page is often not enough.
    private func readOlder(_ node: NodeID) async {
        var gained = 0
        for _ in 0..<InspectorMetrics.transcriptFillPages where gained < InspectorMetrics.transcriptFill {
            guard let older = await readPage(before: node) else { return }
            gained += ChatRows.shown(older, steps: showsSteps).count
        }
    }

    /// Adds the page before the oldest row read. Returns its new rows, or nil when the read failed or the
    /// page holds none: the transcript is then read back to its first row.
    private func readPage(before node: NodeID) async -> [TranscriptItem]? {
        guard let oldest = transcripts[node]?.first else { return nil }
        let before = Page(before: oldest.id, limit: InspectorMetrics.transcriptPage)
        guard let page = try? await hub.transcript(node, before) else { return nil }
        let known = Set((transcripts[node] ?? []).map(\.id))
        let older = page.reversed().filter { !known.contains($0.id) }
        guard !older.isEmpty else {
            readToStart.insert(node)
            return nil
        }
        transcripts[node] = older + (transcripts[node] ?? [])
        return older
    }

    /// A connection's and an artifact's calls come from the sessions that make them, so they read every node.
    func loadEvents(_ node: NodeID, _ kind: NodeKind) async {
        let range = DateInterval(start: world.at.addingTimeInterval(-InspectorMetrics.activityWindow), end: world.at)
        let about: NodeID? = kind == .connection || kind == .artifact ? nil : node
        events[node] = (try? await hub.events(in: range, about: about)) ?? []
    }

    /// One read per key at a time. A request during a read runs once more after it.
    private func refresh(_ key: String, _ body: @escaping @MainActor () async -> Void) {
        if loading.contains(key) {
            stale.insert(key)
            return
        }
        loading.insert(key)
        track(Task { [weak self] in
            await body()
            self?.finish(key, body)
        })
    }

    private func finish(_ key: String, _ body: @escaping @MainActor () async -> Void) {
        loading.remove(key)
        if stale.remove(key) != nil { refresh(key, body) }
    }

    private func track(_ task: Task<Void, Never>) {
        work.append(task)
    }
}
