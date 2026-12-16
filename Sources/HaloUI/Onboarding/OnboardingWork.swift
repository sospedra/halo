import Foundation
import HaloKit

/// What Halo found so far: the counts of the Ready step and of the status line under the sheet.
public struct SkyCount: Sendable, Equatable {
    /// Sessions and teammates in the World, which holds the last 30 days.
    public var sessions: Int
    public var live: Int
    /// Processes and dev servers that run now.
    public var processes: Int
    /// Live sessions that stay read-only until they restart, by priority.
    public var readOnly: [NodeID]
    public var link: WorldFacts.Link
    public var isLive: Bool

    static let running: Set<NodeLook> = [.running, .listening]

    /// `beforeHooks` holds the sessions that were live when the hooks went in. Without hooks every live session is read-only.
    public init(_ world: World, looks: any LookSource, beforeHooks: Set<NodeID>) {
        let facts = WorldFacts(world, looks: looks)
        let nodes = world.nodes.values
        sessions = nodes.filter { ($0.kind == .session || $0.kind == .teammate) && looks.look(of: $0) != .gone }.count
        live = facts.liveSessions.count
        processes = nodes.filter { $0.kind == .process && Self.running.contains(looks.look(of: $0)) }.count
        readOnly = facts.link == .hookless ? facts.liveSessions : facts.liveSessions.filter(beforeHooks.contains)
        link = facts.link
        isLive = facts.isLive
    }
}

/// The one status line of the work behind the sheet, and whether that work is done.
public struct WorkLine: Sendable, Equatable {
    public var text: String
    public var done: Bool

    public init(text: String, done: Bool) {
        self.text = text
        self.done = done
    }
}

/// The status line of each step (§ Screens › Onboarding, the column Work behind it).
/// Core boots behind the sheet, so the line names the work of the step until Core is live.
public enum OnboardingWork {
    public static func line(_ step: Int, _ sky: SkyCount, hooks: SetupLook?) -> WorkLine {
        if sky.link == .absent { return WorkLine(text: "Claude Code is not installed", done: true) }
        if step == OnboardingFlow.first { return WorkLine(text: found(sky.link), done: sky.link != .unknown) }
        if sky.isLive { return WorkLine(text: settled(step, sky, hooks: hooks), done: true) }
        return WorkLine(text: booting(step, sky, hooks: hooks), done: false)
    }

    static func found(_ link: WorldFacts.Link) -> String {
        link == .unknown ? "Looking for Claude Code" : "Claude Code found"
    }

    static func booting(_ step: Int, _ sky: SkyCount, hooks: SetupLook?) -> String {
        let read = count(sky.sessions, "session") + " read"
        switch step {
        case OnboardingFlow.connect: return found(sky.link) + " · " + read
        case OnboardingFlow.permissions: return [setup(hooks, sky.link), read, "\(sky.live) live"].joined(separator: " · ")
        case OnboardingFlow.readSession: return "Reading sessions · \(read) · \(sky.live) live"
        case OnboardingFlow.readSky: return read + " · matching " + count(sky.processes, "process") + " to their sessions"
        case OnboardingFlow.keys: return "Watching " + count(sky.live, "live session") + " · finishing the 30-day history"
        default: return "Finishing the first scan · " + read
        }
    }

    static func settled(_ step: Int, _ sky: SkyCount, hooks: SetupLook?) -> String {
        let read = [count(sky.sessions, "session") + " read", "\(sky.live) live"].joined(separator: " · ")
        switch step {
        case OnboardingFlow.last: return "Setup complete"
        case OnboardingFlow.permissions: return setup(hooks, sky.link) + " · " + read
        default: return read
        }
    }

    /// The hooks step as the status line of step 3 names it. Hooks put in place before this run have no look.
    static func setup(_ hooks: SetupLook?, _ link: WorldFacts.Link) -> String {
        switch hooks {
        case .applied: "Hooks installed"
        case .applying: "Installing hooks"
        case .failed: "Hooks failed"
        case .declined, .missing: "Read-only"
        case nil: link == .hooked ? "Hooks installed" : "Read-only"
        }
    }

    /// "1 session", "2 sessions", "1 process", "5 processes".
    static func count(_ value: Int, _ noun: String) -> String {
        guard value != 1 else { return "1 \(noun)" }
        return "\(value) " + (noun.hasSuffix("s") ? noun + "es" : noun + "s")
    }
}
