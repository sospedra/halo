import Foundation
import HaloKit

/// What a pressed notification button asks for.
public enum NoticeAnswer: Sendable, Equatable {
    case send(Intent)                 // Allow or Deny on a permission notice
    case show(NodeID)                 // Show, or a click on the notice: open Halo with the inspector on the node
}

/// The notification actions of a permission request: Allow and Deny, or Show and Deny for a risky request.
/// Chart 2 picks the buttons. This maps a pressed button back to the request and node of its notice.
public enum NoticeAnswers {
    /// A button on a notice is a click, so Allow is confirmed. A risky notice never offers Allow.
    public static func answer(_ choice: NoticeChoice, on notice: Notice) -> NoticeAnswer? {
        switch (choice, notice.permission) {
        case (.allow, let id?): .send(.decide(id, PermissionClicks.allow))
        case (.deny, let id?): .send(.decide(id, PermissionClicks.deny))
        case (.open, _): notice.node.map(NoticeAnswer.show)
        default: nil
        }
    }
}

/// Wraps the notifier the runtime posts through. It keeps each notice on screen, so a pressed button
/// maps to the request and the node of its own notice.
public actor AnsweringNotifier: Notifier {
    private let base: any Notifier
    private var shown: [NoticeID: Notice] = [:]

    public init(_ base: any Notifier) {
        self.base = base
    }

    public func post(_ notice: Notice) async {
        shown[notice.id] = notice
        await base.post(notice)
    }

    public func retract(_ id: NoticeID) async {
        shown[id] = nil
        await base.retract(id)
    }

    public nonisolated func actions() -> AsyncStream<NoticeAction> {
        base.actions()
    }

    /// What a pressed button asks for. Nil for a notice no longer on screen.
    public func answer(_ action: NoticeAction) -> NoticeAnswer? {
        shown[action.notice].flatMap { NoticeAnswers.answer(action.choice, on: $0) }
    }

    /// Every answer, in the order the buttons were pressed. It ends when the notifier's actions end.
    public nonisolated func answers() -> AsyncStream<NoticeAnswer> {
        let actions = base.actions()
        return AsyncStream { continuation in
            let task = Task {
                for await action in actions {
                    if let answer = await self.answer(action) { continuation.yield(answer) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
