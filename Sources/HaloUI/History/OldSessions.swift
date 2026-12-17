import Foundation
import HaloKit

/// A session that no longer runs and can run again. History lists them, the one that stopped last first.
public struct OldSession: Identifiable, Sendable, Equatable {
    public let id: NodeID
    public var name: String
    /// The name of the project folder.
    public var project: String
    /// When the session stopped.
    public var stopped: Date
    public var finish: Finish?
    /// Resume asked for it, and the World has not shown it live yet.
    public var isResuming: Bool

    /// The old sessions of a World, newest first. Two that stopped together sort by name.
    public static func list(_ world: World, looks: any LookSource, resuming: Set<NodeID> = []) -> [OldSession] {
        world.nodes.values
            .filter { isOld($0, looks) }
            .sorted { ($1.since, $0.name) < ($0.since, $1.name) }
            .map { node in
                OldSession(
                    id: node.id, name: node.name, project: PageText.projectName(node.project), stopped: node.since,
                    finish: world.colors[node.id], isResuming: resuming.contains(node.id)
                )
            }
    }

    /// A session whose process is gone. The graph draws it as an outline, or leaves it out.
    static func isOld(_ node: Node, _ looks: any LookSource) -> Bool {
        (node.kind == .session || node.kind == .teammate) && looks.look(of: node) == .dormant
    }

    /// The line under the name: the project, and how long ago the session stopped.
    func detail(now: Date) -> String {
        project + Captions.separator + "stopped " + Self.age(now.timeIntervalSince(stopped))
    }

    /// An age as the usage capsule writes one: just now, 15 min ago, 3 h ago, 2 d ago.
    static func age(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        if minutes < 48 * 60 { return "\(minutes / 60) h ago" }
        return "\(minutes / (24 * 60)) d ago"
    }
}
