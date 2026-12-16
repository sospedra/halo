import HaloKit
import XCTest

final class StepInterpreterTests: XCTestCase {
    struct Probe: ChartInstance {
        var instance = "n1"
        var open = 0
    }

    typealias Row = StateNode<Probe, Event>

    // MARK: - The test chart

    /// A small session-like chart. Every entry and exit returns a marker effect, so the tests read the order.
    static let chart = Chart<Probe, Event>(id: "test", initial: "live", states: marked([
        "live": Row(on: [
            "turnEnded": [Transition(to: "live.idle")],
            "vanished": [Transition(to: "dormant")],
        ], initial: "live.idle"),
        "live.idle": Row(on: [
            "turnStarted": [Transition(to: "live.working")],
            "measured": [
                Transition(when: { _, _ in false }, run: [mark("first")]),
                Transition(when: { _, _ in true }, run: [mark("second")]),
                Transition(when: { _, _ in true }, run: [mark("third")]),
            ],
        ], after: [(.seconds(60), Transition(to: "live.sleeping"))]),
        "live.sleeping": Row(on: [
            "slept": [Transition(to: "live.sleeping")],
            "timer": [Transition(to: "live.idle")],
        ], after: [(.seconds(600), Transition(to: "dormant"))]),
        "live.working": Row(initial: "live.working.thinking"),
        "live.working.thinking": Row(on: [
            "toolStarted": [Transition(to: "live.working.tool", run: [opened])],
        ]),
        "live.working.tool": Row(on: [
            "toolStarted": [Transition(run: [opened])],
            "turnEnded": [Transition(to: "live.idle", when: { _, event in event.kind == .turnEnded(.interrupted) }, run: [mark("child")])],
        ]),
        "live.blocked": Row(on: ["unblocked": [Transition(to: "live.working", run: [mark("run")])]]),
        "dormant": Row(on: ["appeared": [Transition(to: "live")]]),
        "ended": Row(isFinal: true),
    ]))

    static func mark(_ text: String) -> Action<Probe, Event> {
        { _, _ in [.retract(NoticeID(text))] }
    }

    static let opened: Action<Probe, Event> = { probe, _ in
        probe.open += 1
        return []
    }

    static func marked(_ states: [StatePath: Row]) -> [StatePath: Row] {
        states.reduce(into: [:]) { result, row in
            var node = row.value
            node.entry.insert(mark("in \(row.key)"), at: 0)
            node.exit.insert(mark("out \(row.key)"), at: 0)
            result[row.key] = node
        }
    }

    // MARK: - Helpers

    func event(_ kind: EventKind) -> Event {
        Event(id: EventID("e1"), at: Date(timeIntervalSinceReferenceDate: 0), provider: ProviderID("test"), subject: NodeID("n1"), kind: kind)
    }

    func run(_ kind: EventKind, from state: StatePath, _ probe: inout Probe) -> (StatePath, [Effect]) {
        step(Self.chart, from: state, &probe, event(kind))
    }

    func run(_ kind: EventKind, from state: StatePath) -> (StatePath, [Effect]) {
        var probe = Probe()
        return run(kind, from: state, &probe)
    }

    func marks(_ effects: [Effect]) -> [String] {
        effects.compactMap { effect in
            guard case .retract(let id) = effect else { return nil }
            return id.raw
        }
    }

    func started(_ effects: [Effect]) -> [(TimerID, Duration)] {
        effects.compactMap { effect in
            guard case .startTimer(let id, let after) = effect else { return nil }
            return (id, after)
        }
    }

    func cancelled(_ effects: [Effect]) -> [TimerID] {
        effects.compactMap { effect in
            guard case .cancelTimer(let id) = effect else { return nil }
            return id
        }
    }

    let seed = EventKind.appeared(NodeSeed(kind: .session, project: ProjectID("~/code/halo")))

    // MARK: - Tests

    func test_emptyStateEntersTheInitialStatesTopFirst() {
        let (state, effects) = run(seed, from: "")
        XCTAssertEqual(state, "live.idle")
        XCTAssertEqual(marks(effects), ["in live", "in live.idle"])
        XCTAssertEqual(started(effects).map(\.1), [.seconds(60)])
    }

    func test_transitionOnParentAppliesInEveryChild() {
        let (state, effects) = run(.turnEnded(.ok), from: "live.working.thinking")
        XCTAssertEqual(state, "live.idle")
        XCTAssertEqual(marks(effects), ["out live.working.thinking", "out live.working", "in live.idle"])
    }

    func test_childThatDeclaresTheTriggerShadowsTheParent() {
        let (blockedState, blockedEffects) = run(.turnEnded(.ok), from: "live.working.tool")
        XCTAssertEqual(blockedState, "live.working.tool")
        XCTAssertEqual(blockedEffects, [])

        let (state, effects) = run(.turnEnded(.interrupted), from: "live.working.tool")
        XCTAssertEqual(state, "live.idle")
        XCTAssertEqual(marks(effects), ["out live.working.tool", "out live.working", "child", "in live.idle"])
    }

    func test_firstPassingGuardWins() {
        let (state, effects) = run(.measured(.context(0.5)), from: "live.idle")
        XCTAssertEqual(state, "live.idle")
        XCTAssertEqual(marks(effects), ["second"])
    }

    func test_transitionWithNoTargetRunsItsActionsOnly() {
        var probe = Probe(open: 1)
        let call = ToolCall(id: ToolCallID("t2"), tool: "Read", verb: .read, summary: "README.md")
        let (state, effects) = run(.toolStarted(call), from: "live.working.tool", &probe)
        XCTAssertEqual(state, "live.working.tool")
        XCTAssertEqual(effects, [])
        XCTAssertEqual(probe.open, 2)
    }

    func test_unmatchedEventChangesNothing() {
        var probe = Probe(open: 3)
        let (state, effects) = run(.exited(status: 1), from: "live.idle", &probe)
        XCTAssertEqual(state, "live.idle")
        XCTAssertEqual(effects, [])
        XCTAssertEqual(probe.open, 3)
    }

    func test_afterTimerStartsOnEntryAndCancelsOnExit() throws {
        let (idle, entered) = run(seed, from: "")
        let timer = try XCTUnwrap(started(entered).first?.0)
        let (state, effects) = run(.turnStarted(TurnStart(summary: "go")), from: idle)
        XCTAssertEqual(state, "live.working.thinking")
        XCTAssertEqual(cancelled(effects), [timer])
        XCTAssertEqual(marks(effects), ["out live.idle", "in live.working", "in live.working.thinking"])
    }

    func test_firedAfterTimerTakesItsRow() throws {
        let (idle, entered) = run(seed, from: "")
        let timer = try XCTUnwrap(started(entered).first?.0)
        let (state, effects) = run(.timer(timer), from: idle)
        XCTAssertEqual(state, "live.sleeping")
        XCTAssertEqual(cancelled(effects), [timer])
        XCTAssertEqual(started(effects).map(\.1), [.seconds(600)])
    }

    func test_afterTimerOfAStateNoLongerActiveChangesNothing() throws {
        let (_, entered) = run(seed, from: "")
        let stale = try XCTUnwrap(started(entered).first?.0)
        let (state, effects) = run(.timer(stale), from: "live.working.thinking")
        XCTAssertEqual(state, "live.working.thinking")
        XCTAssertEqual(effects, [])
    }

    func test_timerOfNoAfterRowUsesTheTimerTrigger() {
        let wake = TimerID(chart: "test", instance: "n1", name: "wake")
        let (state, _) = run(.timer(wake), from: "live.sleeping")
        XCTAssertEqual(state, "live.idle")
    }

    func test_exitRunsLeafFirstAndEntryRunsTopFirst() {
        let (dormant, exits) = run(.vanished, from: "live.working.tool")
        XCTAssertEqual(dormant, "dormant")
        XCTAssertEqual(marks(exits), ["out live.working.tool", "out live.working", "out live", "in dormant"])

        let (state, entries) = run(seed, from: dormant)
        XCTAssertEqual(state, "live.idle")
        XCTAssertEqual(marks(entries), ["out dormant", "in live", "in live.idle"])
    }

    func test_effectsComeInExitThenTransitionThenEntryOrder() {
        let (state, effects) = run(.unblocked, from: "live.blocked")
        XCTAssertEqual(state, "live.working.thinking")
        XCTAssertEqual(marks(effects), ["out live.blocked", "run", "in live.working", "in live.working.thinking"])
    }

    func test_targetThatIsTheCurrentStateIsExitedAndEnteredAgain() {
        let (state, effects) = run(.slept(Wake(at: Date(timeIntervalSinceReferenceDate: 600))), from: "live.sleeping")
        XCTAssertEqual(state, "live.sleeping")
        XCTAssertEqual(marks(effects), ["out live.sleeping", "in live.sleeping"])
        XCTAssertEqual(cancelled(effects).count, 1)
        XCTAssertEqual(started(effects).map(\.0), cancelled(effects))
    }

    func test_finalStateIgnoresEveryEvent() {
        let (state, effects) = run(seed, from: "ended")
        XCTAssertEqual(state, "ended")
        XCTAssertEqual(effects, [])
    }

    func test_timersOfTwoInstancesNeverCollide() throws {
        var first = Probe(instance: "a")
        var second = Probe(instance: "b")
        let (_, firstEffects) = step(Self.chart, from: "", &first, event(seed))
        let (_, secondEffects) = step(Self.chart, from: "", &second, event(seed))
        let firstTimer = try XCTUnwrap(started(firstEffects).first?.0)
        let secondTimer = try XCTUnwrap(started(secondEffects).first?.0)
        XCTAssertNotEqual(firstTimer, secondTimer)

        let (state, effects) = step(Self.chart, from: "live.idle", &first, event(.timer(secondTimer)))
        XCTAssertEqual(state, "live.idle")
        XCTAssertEqual(effects, [])
    }
}
