import Foundation
import HaloKit

/// Runs the effects of one reduced event, in order, without waiting on any of them.
/// Persisted events go to the runtime's queue. Notifications keep their order on one lane.
/// A command runs on its own and its answer returns to the loop as `commandEnded`.
/// An end command goes to provider "system": the runtime stops the processes itself.
struct EffectRunner: Sendable {
    let parts: Runtime.Parts
    let patches: Broadcast<WorldPatch>
    let inFlight: InFlight
    let answer: @Sendable (Command, CommandResult) -> Void
    private let notices = SerialLane()

    init(parts: Runtime.Parts, patches: Broadcast<WorldPatch>, inFlight: InFlight, answer: @escaping @Sendable (Command, CommandResult) -> Void) {
        self.parts = parts
        self.patches = patches
        self.inFlight = inFlight
        self.answer = answer
    }

    func run(_ effects: [Effect], into queue: inout PersistQueue) {
        for effect in effects { run(effect, into: &queue) }
    }

    private func run(_ effect: Effect, into queue: inout PersistQueue) {
        let notifier = parts.notifier
        switch effect {
        case .persist(let event): queue.push(event)
        case .publish(let patch): patches.send(patch)
        case .notify(let notice): notices.enqueue { await notifier.post(notice) }
        case .retract(let id): notices.enqueue { await notifier.retract(id) }
        case .command(let provider, let command): send(command, to: provider)
        case .focus(let terminal): focus(terminal)
        case .startTimer(let id, let delay): parts.scheduler.start(id, after: delay)
        case .cancelTimer(let id): parts.scheduler.cancel(id)
        }
    }

    private func send(_ command: Command, to id: ProviderID) {
        if case .end(_, let marks) = command, id == ProcessFeed.provider { return end(marks, for: command) }
        guard let provider = parts.providers[id] else { return answer(command, .unsupported) }
        let answer = answer
        inFlight.start { answer(command, await provider.perform(command)) }
    }

    private func end(_ marks: [ProcessMark], for command: Command) {
        let answer = answer
        let endProcesses = parts.endProcesses
        inFlight.start {
            let stopped = await endProcesses(marks)
            answer(command, stopped ? .done : .refused("Halo could not stop every process of this session."))
        }
    }

    private func focus(_ terminal: TerminalRef) {
        guard let bridge = parts.terminals.first(where: { $0.id == terminal.bridge }) else { return }
        Task { _ = await bridge.focus(terminal) }
    }
}

/// The events reduced and not yet written. The flush writes them in one transaction.
struct PersistQueue {
    private(set) var events: [Event] = []
    private var ids: Set<EventID> = []
    var armed = false

    mutating func push(_ event: Event) {
        guard ids.insert(event.id).inserted else { return }
        events.append(event)
    }

    func holds(_ id: EventID) -> Bool { ids.contains(id) }

    mutating func clear() {
        events = []
        ids = []
    }
}
