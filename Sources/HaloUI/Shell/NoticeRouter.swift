import Foundation
import HaloKit

/// The last step before the system (§ Notifications). Notices that arrive within 5 s merge into one,
/// and a node whose inspector is open in the focused window gets none. The reducer already dropped
/// the notices of a muted node or project, of a switched-off kind, and of an agent that owns its notices.
public actor NoticeRouter: Notifier {
    public static let mergeWindow: TimeInterval = 5

    private let base: any Notifier
    private let now: @Sendable () -> Date
    private var group = NoticeGroup()
    private var watched: NodeID?

    public init(_ base: any Notifier, now: @escaping @Sendable () -> Date = Date.init) {
        self.base = base
        self.now = now
    }

    /// The node the focused window inspects, or nil when the window is not focused or the panel is closed.
    public func watch(_ node: NodeID?) {
        watched = node
    }

    public func post(_ notice: Notice) async {
        guard notice.node == nil || notice.node != watched else { return }
        for step in group.add(notice, at: now()) {
            switch step {
            case .post(let next): await base.post(next)
            case .retract(let id): await base.retract(id)
            }
        }
    }

    public func retract(_ id: NoticeID) async {
        group.forget(id)
        await base.retract(id)
    }

    public nonisolated func actions() -> AsyncStream<NoticeAction> {
        base.actions()
    }
}

/// Which notice goes out, and which merged notice replaces the one on screen.
public struct NoticeGroup: Sendable, Equatable {
    public enum Step: Sendable, Equatable {
        case post(Notice)
        case retract(NoticeID)
    }

    private var members: [Notice] = []
    private var shown: NoticeID?
    private var last: Date?

    public init() {}

    /// A notice that answers a permission keeps its own buttons, so it never merges.
    public mutating func add(_ notice: Notice, at moment: Date) -> [Step] {
        guard notice.permission == nil else { return [.post(notice)] }
        let joins = last.map { moment.timeIntervalSince($0) < NoticeRouter.mergeWindow } ?? false
        last = moment
        guard joins, let previous = shown else { return start(notice) }
        members.append(notice)
        let merged = Self.merge(members)
        shown = merged.id
        return [.retract(previous), .post(merged)]
    }

    public mutating func forget(_ id: NoticeID) {
        members.removeAll { $0.id == id }
    }

    private mutating func start(_ notice: Notice) -> [Step] {
        members = [notice]
        shown = notice.id
        return [.post(notice)]
    }

    /// One notice for the group: a count, each member on one line, and the newest node for a click.
    static func merge(_ notices: [Notice]) -> Notice {
        let newest = notices[notices.count - 1]
        let lines = notices.map { "\($0.title): \($0.body)" }
        return Notice(
            id: NoticeID("merged/\(newest.id.raw)"), kind: newest.kind, title: "\(notices.count) updates",
            body: lines.joined(separator: " · "), node: newest.node
        )
    }
}
