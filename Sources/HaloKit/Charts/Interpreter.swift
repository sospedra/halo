import Foundation

/// The statechart interpreter behind `step`.
///
/// 1. An empty state means the instance has not started. Any event enters `Chart.initial`.
/// 2. The deepest active state that declares the trigger owns it. Its first transition whose guard passes wins.
///    A parent's transition applies only when no active child declares the same trigger.
/// 3. A transition with no target runs its actions only.
/// 4. A transition exits the states below its domain, leaf first. Then it runs its own actions.
///    Then it enters the states below its domain, top first. The domain is the deepest common ancestor
///    of the current state and the target. A target that is the current state, or one of its ancestors,
///    is exited and entered again.
/// 5. A compound target enters its `initial` child, down to a leaf.
/// 6. Entering a state starts its `after` timers. Exiting it cancels them. A fired timer takes its row.
///    A fired timer of a state that is no longer active changes nothing.
/// 7. A final state ignores every event.
struct Interpreter<Context: ChartInstance, Input: ChartEvent> {
    let chart: Chart<Context, Input>

    static var afterPrefix: String { "after:" }

    func step(from state: StatePath, _ context: inout Context, _ event: Input) -> (StatePath, [Effect]) {
        if state.isEmpty { return start(&context, event) }
        if chart.states[state]?.isFinal == true { return (state, []) }
        guard let transition = select(in: state, context, event) else { return (state, []) }
        return take(transition, from: state, &context, event)
    }

    private func start(_ context: inout Context, _ event: Input) -> (StatePath, [Effect]) {
        let leaf = resolve(chart.initial)
        var effects: [Effect] = []
        for path in Path.chain(leaf) { effects += enter(path, &context, event) }
        return (leaf, effects)
    }

    private func select(in state: StatePath, _ context: Context, _ event: Input) -> Transition<Context, Input>? {
        if let timer = event.firedTimer, isAfterTimer(timer) {
            return afterRow(timer, in: state, context).flatMap { $0.passes(context, event) ? $0 : nil }
        }
        for path in Path.chain(state).reversed() {
            guard let rows = chart.states[path]?.on[event.trigger] else { continue }
            return rows.first { $0.passes(context, event) }
        }
        return nil
    }

    private func take(
        _ transition: Transition<Context, Input>, from state: StatePath,
        _ context: inout Context, _ event: Input
    ) -> (StatePath, [Effect]) {
        guard let target = transition.to else { return (state, run(transition.run, &context, event)) }
        let leaf = resolve(target)
        let domain = Path.domain(from: state, to: target)
        var effects: [Effect] = []
        for path in Path.chain(state, below: domain).reversed() { effects += exit(path, &context, event) }
        effects += run(transition.run, &context, event)
        for path in Path.chain(leaf, below: domain) { effects += enter(path, &context, event) }
        return (leaf, effects)
    }

    private func enter(_ path: StatePath, _ context: inout Context, _ event: Input) -> [Effect] {
        guard let node = chart.states[path] else { return [] }
        let effects = run(node.entry, &context, event)
        let instance = context.instance
        return effects + node.after.indices.map { .startTimer(timerID(path, $0, instance), node.after[$0].0) }
    }

    private func exit(_ path: StatePath, _ context: inout Context, _ event: Input) -> [Effect] {
        guard let node = chart.states[path] else { return [] }
        let effects = run(node.exit, &context, event)
        let instance = context.instance
        return effects + node.after.indices.map { .cancelTimer(timerID(path, $0, instance)) }
    }

    private func run(_ actions: [Action<Context, Input>], _ context: inout Context, _ event: Input) -> [Effect] {
        var effects: [Effect] = []
        for action in actions { effects += action(&context, event) }
        return effects
    }

    private func resolve(_ target: StatePath) -> StatePath {
        var leaf = target
        while let child = chart.states[leaf]?.initial, Path.isAncestor(leaf, of: child) { leaf = child }
        return leaf
    }

    private func isAfterTimer(_ timer: TimerID) -> Bool {
        timer.chart == chart.id && timer.name.hasPrefix(Self.afterPrefix)
    }

    private func afterRow(_ timer: TimerID, in state: StatePath, _ context: Context) -> Transition<Context, Input>? {
        for path in Path.chain(state) {
            let rows = chart.states[path]?.after ?? []
            if let index = rows.indices.first(where: { timerID(path, $0, context.instance) == timer }) {
                return rows[index].1
            }
        }
        return nil
    }

    /// The `after` timers of a state and its ancestors, started again with the time left after `elapsed`.
    func rearm(_ state: StatePath, instance: String, elapsed: Duration) -> [Effect] {
        Path.chain(state).flatMap { path in
            let rows = chart.states[path]?.after ?? []
            return rows.indices.map { index -> Effect in
                .startTimer(timerID(path, index, instance), max(Duration.zero, rows[index].0 - elapsed))
            }
        }
    }

    private func timerID(_ path: StatePath, _ index: Int, _ instance: String) -> TimerID {
        TimerID(chart: chart.id, instance: instance, name: "\(Self.afterPrefix)\(path):\(index)")
    }
}

extension Transition {
    func passes(_ context: Context, _ event: Input) -> Bool { when?(context, event) ?? true }
}

/// Dotted state paths. "live.working.tool" lives in "live.working", which lives in "live".
enum Path {
    /// The path and its ancestors, top first.
    static func chain(_ path: StatePath) -> [StatePath] {
        let parts = path.split(separator: ".")
        return parts.indices.map { parts[...$0].joined(separator: ".") }
    }

    static func chain(_ path: StatePath, below domain: StatePath) -> [StatePath] {
        chain(path).filter { depth($0) > depth(domain) }
    }

    static func depth(_ path: StatePath) -> Int { path.split(separator: ".").count }

    static func isAncestor(_ ancestor: StatePath, of path: StatePath) -> Bool { path.hasPrefix(ancestor + ".") }

    static func parent(_ path: StatePath) -> StatePath { path.split(separator: ".").dropLast().joined(separator: ".") }

    static func common(_ a: StatePath, _ b: StatePath) -> StatePath {
        let shared = zip(a.split(separator: "."), b.split(separator: ".")).prefix { $0 == $1 }
        return shared.map(\.0).joined(separator: ".")
    }

    static func domain(from state: StatePath, to target: StatePath) -> StatePath {
        let shared = common(state, target)
        return shared == target ? parent(target) : shared
    }
}
