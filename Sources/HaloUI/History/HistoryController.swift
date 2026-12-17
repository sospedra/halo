import Foundation
import HaloKit
import SwiftUI

/// How the History screen reads time and draws its graph.
public struct HistoryOptions: Sendable {
    public var calendar = Calendar.current
    /// Now. A replay run passes the time of the World, so a recorded day reads as today.
    public var now: @MainActor @Sendable () -> Date = { Date() }
    /// Play moves the playhead on its own clock. Tests turn it off and call `tick`.
    public var plays = true
    /// The size of the replayed graph's scene, and its layout. The view resizes the scene to the window.
    public var size = Metrics.window
    public var layout: ForceLayout?

    public init() {}
}

/// The History keys by their names in the default table of the KeyMap. A remapped key reaches History by this name.
public enum HistoryKeys {
    public static let play = KeyCommand.play.name, stepBack = KeyCommand.stepBack.name, stepForward = KeyCommand.stepForward.name
    public static let previousMark = KeyCommand.previousMark.name, nextMark = KeyCommand.nextMark.name
    public static let slower = KeyCommand.slower.name, faster = KeyCommand.faster.name
}

/// What the upper part of the History screen shows.
public enum HistoryStage: Sendable, Equatable {
    /// At now: the old sessions.
    case sessions
    /// At a past moment: the graph as it was.
    case replay
}

/// The History screen of one window (§ Screens › History): the range and its tape, the playhead and the World
/// at it, play and its speed, the event list filter, the old sessions and the inspector.
/// It never draws the live World: at now its graph is empty and rests, and the old sessions show in its place.
/// Chart 12 owns the time region. The window steps it, then calls `follow`, `perform` and `react`.
@MainActor @Observable
public final class HistoryController {
    public let scene: GraphScene
    public let model: ShellModel
    public private(set) var range = HistoryRange.today
    public private(set) var speed = HistoryMetrics.speeds[0]
    public private(set) var filter = HistoryFilter.all
    public private(set) var playhead: Date
    public private(set) var tape: HistoryTape
    /// The time region of chart 12, as the screen last followed it.
    public private(set) var time = UITime.live
    /// The History view is up.
    public private(set) var isShown = false
    public var usageMode = UsageMode.window
    /// Cache tokens join the tokens per hour. Off by default, because they dwarf the rest.
    public var cacheTokens = false
    /// The inspector of History: an old session with its transcript, or in a replay the node as it was at the
    /// playhead, read-only.
    public private(set) var inspector: InspectorController?
    /// The old sessions that Resume asked for and the World has not shown live yet.
    public private(set) var resuming: Set<NodeID> = []
    /// The reason the hub refused the last Resume.
    public private(set) var notice: String?

    /// Steps chart 12. The window passes its own handler, so everything in it follows the chart.
    @ObservationIgnored public var chart: @MainActor (UIEvent) -> Void = { _ in }
    @ObservationIgnored let hub: any Hub
    @ObservationIgnored let options: HistoryOptions
    @ObservationIgnored private var replayed: World?
    @ObservationIgnored private var inspected: NodeID?
    @ObservationIgnored private var inspectorWidth = InspectorMetrics.width
    @ObservationIgnored private var target: Date?
    @ObservationIgnored private var seeking: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var reloading: Task<Void, Never>?
    @ObservationIgnored private var playing: Task<Void, Never>?
    @ObservationIgnored private var fitting: Task<Void, Never>?
    @ObservationIgnored private var asking: [NodeID: Task<Void, Never>] = [:]
    /// Where History last put the camera. A zoom or a pan moves it away, and History then leaves it until ⌘0.
    @ObservationIgnored private var fitted: CameraPose?

    /// Captions of a replay count from the moment shown, not from the wall clock.
    static let stopped = Date(timeIntervalSinceReferenceDate: 0)
    static let surface = SurfaceID("window")

    public init(hub: any Hub, model: ShellModel, options: HistoryOptions = HistoryOptions()) {
        self.hub = hub
        self.model = model
        self.options = options
        scene = GraphScene(size: options.size, looks: model.looks, layout: options.layout ?? ForceLayout())
        let now = options.now()
        let interval = HistoryRange.today.interval(now: now, calendar: options.calendar)
        tape = HistoryTape(range: .today, interval: interval, axis: interval)
        playhead = now
        scene.wallClock = { HistoryController.stopped }
        scene.rests = true
        scene.onSelect = { [weak self] node in self?.select(node) }
    }

    // MARK: - What the screen reads

    /// Time is replay and the History view is up.
    public var isReplay: Bool { isShown && time != .live }

    /// The old sessions at now, the graph as it was at a past moment.
    public var stage: HistoryStage { time == .live ? .sessions : .replay }

    /// The inspector the window shows in History, while it is open.
    public var shownInspector: InspectorController? {
        guard isShown, let inspector, inspector.isOpen else { return nil }
        return inspector
    }

    /// The sessions that no longer run, the one that stopped last first.
    public var sessions: [OldSession] { OldSession.list(model.world, looks: model.looks, resuming: resuming) }

    public var clock: HistoryClock { HistoryClock(calendar: options.calendar) }

    /// The caption at the top left: 14:32 · Tuesday 15 Dec · as it was.
    public var caption: (time: String, rest: String) {
        (clock.time(playhead), " · \(clock.day(playhead)) · " + (time == .live ? "now" : "as it was"))
    }

    /// The rows of the event list: the filter's rows at or before the playhead, newest first.
    public var rows: [HistoryRow] { tape.rows(before: playhead, filter: filter) }

    public var rangeTitle: String { range.caption(tape.axis, calendar: options.calendar) }

    // MARK: - Chart 12

    /// Follows the view and time regions after the window stepped chart 12.
    public func follow(_ ui: UIMachine, from _: UIMachine) {
        sync(ui)
    }

    /// Brings the screen in line with chart 12. It compares with what the screen last followed, so a second call changes nothing.
    private func sync(_ ui: UIMachine) {
        let switched = ui.isHistory != isShown
        if switched { ui.isHistory ? enter() : leave() }
        if switched || ui.time != time { set(ui.time) }
    }

    private func enter() {
        isShown = true
        load()
    }

    private func leave() {
        isShown = false
        stopPlaying()
        inspected = nil
        inspector = nil
        resuming = []
        notice = nil
    }

    private func set(_ next: UITime) {
        let wasLive = time == .live
        time = next
        stopPlaying()
        switch next {
        case .live: goLive()
        case .paused: freeze(from: wasLive)
        case .playing:
            freeze(from: wasLive)
            startPlaying()
        }
    }

    /// ⌘L, the Back to live pill, or the end of play: the playhead goes to now. The graph empties and rests,
    /// and the old sessions show in its place.
    private func goLive() {
        replayed = nil
        inspected = nil
        inspector = nil
        fitted = nil
        playhead = options.now()
        scene.show(World(at: playhead))
        scene.rests = true
    }

    /// A replay starts where the playhead stands, on the session whose transcript History showed.
    private func freeze(from live: Bool) {
        guard live else { return refreshInspector() }
        scene.rests = false
        seek(to: playhead)
    }

    // MARK: - Keys

    /// K24 to K27, from the key router after chart 12 took the key. True when History used it.
    public func perform(_ command: KeyCommand) -> Bool {
        sync(model.ui)
        return press(command.name)
    }

    /// A History key by its name in the default table, and esc for the replay inspector. True when History used it.
    public func press(_ key: String) -> Bool {
        guard isShown, model.ui.overlay == .none else { return false }
        switch key {
        case HistoryKeys.stepBack, HistoryKeys.stepForward: return step(key == HistoryKeys.stepForward ? 1 : -1, where: filter.admits)
        case HistoryKeys.previousMark, HistoryKeys.nextMark: return jump(key == HistoryKeys.nextMark ? 1 : -1)
        case HistoryKeys.slower, HistoryKeys.faster: return faster(key == HistoryKeys.faster ? 1 : -1)
        case HistoryKeys.play: return time == .live ? playFromStart() : false
        case UIKeys.escape: return closeInspector()
        case UIKeys.fit: return fitAgain()
        default: return false
        }
    }

    /// VoiceOver's adjust on the lanes: the playhead moves one row of the event list, as ← and → do.
    public func adjust(by direction: Int) {
        if time != .paused { chart(.scrub) }
        _ = step(direction, where: filter.admits)
    }

    /// K25: the playhead moves to the next or previous row of the event list.
    private func step(_ direction: Int, where admits: (HistoryRow) -> Bool) -> Bool {
        guard time != .live else { return false }
        if let row = tape.row(from: playhead, step: direction, where: admits) { seek(to: row.at) }
        return true
    }

    /// K26: the next or previous wait or error. It leaves live or play, as a drag does.
    private func jump(_ direction: Int) -> Bool {
        if time != .paused { chart(.scrub) }
        return step(direction, where: \.isWaitOrError)
    }

    /// K27: the next speed of 1, 8 and 60.
    private func faster(_ steps: Int) -> Bool {
        let speeds = HistoryMetrics.speeds
        let index = (speeds.firstIndex(of: speed) ?? 0) + steps
        speed = speeds[min(max(index, 0), speeds.count - 1)]
        return true
    }

    /// Space while live plays the range from its start.
    private func playFromStart() -> Bool {
        chart(.scrub)
        seek(to: tape.axis.start)
        chart(.key(UIKeys.space))
        return true
    }

    private func closeInspector() -> Bool {
        guard let inspector = shownInspector else { return false }
        inspector.close()
        inspected = nil
        return true
    }

    /// K6 in a replay: the graph as it was fits its space again.
    private func fitAgain() -> Bool {
        guard time != .live else { return false }
        fit(animated: true)
        return true
    }

    // MARK: - Controls

    /// A drag on the timeline, or a click on a row: the playhead moves there, and time leaves live and play.
    public func scrub(to moment: Date) {
        if time != .paused { chart(.scrub) }
        seek(to: moment)
    }

    /// The Play button: play, pause, or from live, play the range from its start.
    public func playOrPause() {
        if time == .live { _ = playFromStart() } else { chart(.key(UIKeys.space)) }
    }

    public func choose(speed: Double) {
        self.speed = HistoryMetrics.speeds.contains(speed) ? speed : self.speed
    }

    public func choose(filter: HistoryFilter) {
        self.filter = filter
    }

    public func choose(range: HistoryRange) {
        self.range = range
        load()
    }

    /// A click on a lane segment, or on a node of the replayed graph: the inspector on that node at that moment.
    public func inspect(_ node: NodeID, at moment: Date? = nil) {
        inspected = node
        inspector = nil
        guard let moment else { return refreshInspector() }
        scrub(to: moment)
    }

    /// A click on the replayed graph opens the inspector on that node as it was.
    private func select(_ node: NodeID?) {
        guard time != .live, let node else { return }
        inspect(node)
    }

    // MARK: - Old sessions

    /// Resume on a row: the hub starts the session again. The row leaves the list when the World shows it live.
    public func resume(_ session: NodeID) {
        guard !resuming.contains(session) else { return }
        resuming.insert(session)
        notice = nil
        asking[session] = Task { [weak self, hub] in
            let answer = await hub.send(.resume(session, prompt: nil), from: HistoryController.surface)
            self?.heard(answer, about: session)
        }
    }

    private func heard(_ answer: IntentResult, about session: NodeID) {
        asking[session] = nil
        guard isShown, case .refused(let reason) = answer else { return }
        resuming.remove(session)
        notice = reason
    }

    /// Open transcript on a row: the inspector on that session, at its Chat tab. It has no composer.
    /// Its own Resume goes to the hub, as the row's does.
    public func openTranscript(_ session: NodeID) {
        guard isShown, time == .live else { return }
        let next = InspectorController(hub: hub, world: model.world, readOnly: true)
        next.resize(to: inspector?.width ?? inspectorWidth)
        next.open(session, tab: .chat)
        inspected = session
        inspector = next
    }

    // MARK: - Seeking

    /// Moves the playhead and asks the hub for the World there. One seek runs at a time and the newest target wins.
    public func seek(to moment: Date) {
        playhead = min(max(moment, tape.interval.start), max(tape.interval.end, options.now()))
        target = playhead
        guard seeking == nil else { return }
        seeking = Task { [weak self] in await self?.seekUntilDone() }
    }

    private func seekUntilDone() async {
        while let moment = target {
            target = nil
            guard let world = try? await hub.world(at: moment) else { continue }
            show(world, at: moment)
        }
        seeking = nil
    }

    private func show(_ world: World, at moment: Date) {
        guard isReplay else { return }
        var shown = world
        shown.at = max(world.at, moment)
        replayed = shown
        scene.record(tape.events(within: ActivityMeter.window, before: moment))
        scene.show(shown)
        if time == .paused { refreshInspector() }
        fitSoon()
    }

    /// The replay inspector reads a new World at each stop of the playhead. A panel closed by its own button stays closed.
    private func refreshInspector() {
        if let inspector, !inspector.isOpen { inspected = nil }
        guard let node = inspected, let world = replayed, world.nodes[node] != nil else {
            inspector = nil
            return
        }
        let previous = inspector
        inspectorWidth = previous?.width ?? inspectorWidth
        let next = InspectorController(hub: MomentHub(base: hub, world: world), world: world, readOnly: true)
        next.resize(to: inspectorWidth)
        next.open(node, tab: previous?.current == node ? previous?.tab : nil)
        inspector = next
    }

    // MARK: - Play

    private func startPlaying() {
        guard options.plays, playing == nil else { return }
        playing = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: HistoryMetrics.playTick)
                guard !Task.isCancelled, let self else { return }
                tick(HistoryMetrics.playTick.seconds)
            }
        }
    }

    private func stopPlaying() {
        playing?.cancel()
        playing = nil
    }

    /// One step of play: the playhead moves the elapsed time times the speed. At now, time goes live.
    public func tick(_ elapsed: TimeInterval) {
        guard time == .playing else { return }
        let next = playhead.addingTimeInterval(elapsed * speed)
        guard next < tape.interval.end else { return chart(.key(UIKeys.live)) }
        seek(to: next)
    }

    // MARK: - The live World and the range

    /// A patch of the live World. At now, the old sessions and their inspector follow it, and the range reads
    /// again soon after. History's graph never draws it.
    public func react(to patch: WorldPatch) {
        guard isShown, time == .live else { return }
        playhead = options.now()
        forgetResumed()
        inspector?.apply(patch)
        reloadSoon()
    }

    /// A session the World shows live again is no longer one History resumes.
    private func forgetResumed() {
        guard !resuming.isEmpty else { return }
        resuming = resuming.filter { id in model.world.nodes[id].map { OldSession.isOld($0, model.looks) } ?? false }
    }

    private func reloadSoon() {
        guard reloading == nil else { return }
        reloading = Task { [weak self] in
            try? await Task.sleep(for: HistoryMetrics.liveRefresh)
            self?.reloading = nil
            self?.load()
        }
    }

    /// Reads the range again: the World at its start and its events, then one pass of the reducer off the main actor.
    private func load() {
        let interval = range.interval(now: options.now(), calendar: options.calendar)
        loading?.cancel()
        loading = Task { [weak self] in await self?.read(interval) }
    }

    private func read(_ interval: DateInterval) async {
        guard let start = try? await hub.world(at: interval.start), let events = try? await hub.events(in: interval, about: nil) else { return }
        var input = HistoryTape.Input(range: range, interval: interval, start: start)
        input.end = try? await hub.world(at: interval.end)
        input.events = events
        input.looks = model.looks
        input.calendar = options.calendar
        input.showsUnknown = model.world.settings[HistoryTape.debugKey] == .bool(true)
        let work = Task.detached(priority: .userInitiated) { HistoryTape.make(input) }
        let tape = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        self.tape = tape
        if time == .live { playhead = interval.end }
    }

    // MARK: - Camera

    private func fitSoon() {
        guard fitting == nil else { return }
        fitting = Task { [weak self] in
            try? await Task.sleep(for: HistoryMetrics.fitDelay)
            self?.fitting = nil
            self?.fitIfHeld()
        }
    }

    /// The fit holds while the camera is where History last put it.
    private func fitIfHeld() {
        guard time != .live, fitted.map({ GraphScene.near($0, scene.pose) }) ?? true else { return }
        fit(animated: true)
    }

    /// Fits the graph as it was into the space the chrome leaves (⌘0, K6).
    public func fit(animated: Bool) {
        guard let bounds = scene.contentBounds() else { return }
        let pose = HistoryLayout(size: scene.size).pose(fitting: bounds)
        fitted = pose
        scene.move(to: pose, animated: animated)
    }

    /// Waits for the range read, the seeks and the Resume answers this controller started.
    /// Tests use it in place of a clock.
    public func settle() async {
        while let task = loading ?? seeking ?? asking.values.first {
            await task.value
            if loading == task { loading = nil }
            if seeking == task { seeking = nil }
        }
        await inspector?.settle()
    }
}

extension Duration {
    var seconds: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
