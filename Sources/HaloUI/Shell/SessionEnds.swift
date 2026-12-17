import HaloKit
import SwiftUI

/// A line the window shows when Halo did less than the person asked.
public struct WindowNotice: Identifiable, Sendable, Equatable {
    public let id: Int
    public let text: String
}

/// End session… and Stop all sessions, from a menu item to the hub (round 1, items 4 and 6).
/// Each time Halo ends less than the person asked, the window says why in a notice.
@MainActor @Observable public final class SessionEnds {
    public private(set) var notices: [WindowNotice] = []
    /// Runs after each new notice, so the app can show the window that holds it.
    @ObservationIgnored public var onNotice: @MainActor () -> Void = {}
    @ObservationIgnored private let hub: any Hub
    @ObservationIgnored private let surface: SurfaceID
    @ObservationIgnored private var count = 0

    public init(hub: any Hub, surface: SurfaceID) {
        self.hub = hub
        self.surface = surface
    }

    /// Sends the intent of an item the person confirmed. An item that is off sends nothing and says why.
    public func run(_ action: SessionAction, in world: World) async {
        guard action.isEnabled else { return say(action.reason.map(EndWords.sentence)) }
        guard case .refused(let reason) = await hub.send(action.intent, from: surface) else {
            return say(EndWords.left(action, in: world))
        }
        say(EndWords.refused(action, reason, in: world))
    }

    /// The runtime could not stop every process of an end command. `marks` are the processes of that command.
    public func stillRuns(_ marks: [ProcessMark], in world: World) {
        say(EndWords.stillRuns(marks, in: world))
    }

    public func dismiss(_ notice: WindowNotice) {
        notices.removeAll { $0.id == notice.id }
    }

    private func say(_ text: String?) {
        guard let text else { return }
        count += 1
        notices.append(WindowNotice(id: count, text: text))
        onNotice()
    }
}

/// The words of the notices: what Halo could not do, then why.
enum EndWords {
    static let processRuns = "One of its processes still runs"

    /// The hub refused the intent of an item.
    static func refused(_ action: SessionAction, _ reason: String, in world: World) -> String {
        "\(failure(action.intent, in: world)). \(sentence(reason))"
    }

    static func failure(_ intent: Intent, in world: World) -> String {
        switch intent {
        case .end(let session): "Halo could not end \(world.nodes[session]?.name ?? "a session")"
        case .park: "Halo could not stop the sessions"
        default: "Halo could not do this"
        }
    }

    /// Stop all sessions ends only the sessions whose process Halo knows. Nil when it ends them all.
    static func left(_ action: SessionAction, in world: World) -> String? {
        guard action.intent == .park else { return nil }
        let left = world.liveSessions.filter { !world.canEnd($0) }.count
        switch left {
        case 0: return nil
        case 1: return "Halo left 1 session running. It does not know its process."
        default: return "Halo left \(left) sessions running. It does not know their processes."
        }
    }

    /// The session of an end command is the one whose own process is among the marks.
    static func stillRuns(_ marks: [ProcessMark], in world: World) -> String {
        let agents = Set(marks.filter(\.isAgent).map(\.pid))
        let session = world.nodes.values.first { node in
            node.kind == .session && node.facts.pid.map(agents.contains) ?? false
        }
        return "Halo could not end \(session?.name ?? "a session"). \(sentence(processRuns))"
    }

    /// A reason as one sentence, whether or not its writer ended it with a period.
    static func sentence(_ reason: String) -> String {
        reason.hasSuffix(".") ? reason : reason + "."
    }
}

/// One banner per notice, under the banners that already show. Dismiss takes it away.
public struct SessionNotices: View {
    let ends: SessionEnds
    let above: Int

    /// `above` counts the banners that already show, so these start under them.
    public init(ends: SessionEnds, above: Int = 0) {
        self.ends = ends
        self.above = above
    }

    public var body: some View {
        VStack(spacing: ToolbarMetrics.spacing) {
            ForEach(ends.notices) { notice in
                HStack(spacing: ToolbarMetrics.iconGap) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    Text(notice.text)
                    BannerButton(title: "Dismiss", primary: true) { ends.dismiss(notice) }
                }
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.primary.ink)
                .padding(.horizontal, ToolbarMetrics.paddingX)
                .frame(height: ToolbarMetrics.height)
                .haloGlass(Capsule())
                .accessibilityElement(children: .contain)
            }
            Spacer()
        }
        .padding(.top, above > 0 ? GraphChrome(banners: above).top + ToolbarMetrics.spacing : ToolbarMetrics.bannerTop)
    }
}
