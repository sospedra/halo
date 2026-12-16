import Foundation
import HaloKit

/// The new session sheet of one window: the form, and what the hub and the agent answered to its Start.
/// Chart 12 opens and closes the sheet. The start itself goes to the core as `Intent.start`.
@MainActor @Observable
public final class NewSessionController {
    public private(set) var form = NewSessionForm()
    public private(set) var status = NewSessionStatus.editing

    /// What the agents can do now. The sheet offers Start only when they can start a session.
    @ObservationIgnored public var capabilities: @MainActor () -> Capabilities = { [] }
    /// Closes the sheet through chart 12, after a start the agent took.
    @ObservationIgnored public var close: @MainActor () -> Void = {}
    @ObservationIgnored let hub: any Hub
    @ObservationIgnored let surface = SurfaceID("window")
    /// The form as it opened. A form still equal to it takes the suggested folder again at the next open.
    @ObservationIgnored private var opened = NewSessionForm()
    @ObservationIgnored private var work: [Task<Void, Never>] = []

    public init(hub: any Hub) {
        self.hub = hub
    }

    public var offersStart: Bool { capabilities().contains(.start) }

    /// True when Start sends: the agent can start, the form is complete, and no start waits for an answer.
    public var canStart: Bool { offersStart && form.intent != nil && status != .starting }

    /// Opens the form when chart 12 opens the sheet.
    public func follow(_ ui: UIMachine, from before: UIMachine, in world: World) {
        guard ui.overlay == .newSession, before.overlay != .newSession else { return }
        open(in: world)
    }

    /// An untouched form takes the suggested folder again. A draft stays, so a click beside the sheet loses nothing.
    public func open(in world: World) {
        guard form == opened else { return }
        opened = .fresh(in: world)
        form = opened
    }

    /// A change to one field. It clears the answer to the last Start, unless a start still waits.
    public func set(_ field: WritableKeyPath<NewSessionForm, String>, _ value: String) {
        form[keyPath: field] = value
        if status != .starting { status = .editing }
    }

    /// Start: sends the intent. A refusal of the hub shows at once. The agent's answer comes through `answer`.
    public func start() {
        guard canStart, let intent = form.intent else { return }
        status = .starting
        let hub = hub
        let surface = surface
        work.append(Task { [weak self] in
            let result = await hub.send(intent, from: surface)
            guard case .refused(let reason) = result else { return }
            self?.answer(.refused(reason))
        })
    }

    /// The agent's answer to the start command, which the app forwards. Only a start in flight takes one.
    public func answer(_ result: CommandResult) {
        guard status == .starting else { return }
        switch result {
        case .done, .held: started()
        case .refused(let reason): status = .refused(reason)
        case .unsupported: status = .unsupported
        }
    }

    /// Waits for every hub call the sheet started. Tests use it in place of a clock.
    public func settle() async {
        while !work.isEmpty {
            let pending = work
            work.removeAll()
            for task in pending { await task.value }
        }
    }

    private func started() {
        status = .editing
        opened = NewSessionForm()
        form = opened
        close()
    }
}
