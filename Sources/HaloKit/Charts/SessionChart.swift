import Foundation

extension Charts {
    /// Chart 1. One instance per session, subagent and teammate. States: live.idle, live.working.thinking, live.working.tool, live.blocked, live.sleeping, dormant, ended.
    public static let session = Chart<EmptyContext, Event>(id: "session", initial: "live.idle", states: [:])
}
