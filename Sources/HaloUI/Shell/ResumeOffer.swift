import HaloKit
import SwiftUI

/// A parked session, as the launch sheet lists it.
public struct ParkedRow: Identifiable, Sendable, Equatable {
    public let id: NodeID
    public let name: String
    public let project: String
    public let isHidden: Bool
}

/// The launch sheet "Resume N sessions" (round 1, items 8 and 9). It opens once per launch, when the first
/// scan ends with parked sessions and the setting "sessions.resumeAtLaunch" asks. With `always` and `never`
/// the core already resumed or forgot them, so no row is left. A hidden session starts with no tick.
@MainActor @Observable public final class ResumeOffer {
    public private(set) var rows: [ParkedRow] = []
    public private(set) var ticked: Set<NodeID> = []
    /// True once this launch decided whether to ask. Later Worlds change nothing.
    @ObservationIgnored public private(set) var decided = false
    @ObservationIgnored public var send: @MainActor (Intent) -> Void

    public init(send: @escaping @MainActor (Intent) -> Void = { _ in }) {
        self.send = send
    }

    public var isOpen: Bool { !rows.isEmpty }

    public var title: String { rows.count == 1 ? "Resume 1 session" : "Resume \(rows.count) sessions" }

    /// Takes each World the window shows. `isLive` says the first scan ended (chart 10).
    public func observe(_ world: World, isLive: Bool) {
        guard isLive, !decided else { return }
        decided = true
        rows = Self.rows(world)
        ticked = Set(rows.filter { !$0.isHidden }.map(\.id))
    }

    public func toggle(_ id: NodeID) {
        if ticked.remove(id) == nil { ticked.insert(id) }
    }

    /// Resumes the ticked sessions. The core forgets the rest.
    public func resume() {
        answer(rows.map(\.id).filter(ticked.contains))
    }

    /// Resumes none. The sessions stay on the graph as dormant, and each can still resume from there.
    public func notNow() {
        answer([])
    }

    private func answer(_ nodes: [NodeID]) {
        guard isOpen else { return }
        rows = []
        ticked = []
        send(.resumeParked(nodes))
    }

    static func rows(_ world: World) -> [ParkedRow] {
        world.parkedSessions.compactMap { id in
            world.nodes[id].map {
                ParkedRow(id: id, name: $0.name, project: PageText.projectName($0.project), isHidden: world.isHidden(id))
            }
        }
    }
}

/// The sheet over the window, at the place of the new session sheet.
public struct ResumeOverlay: View {
    let offer: ResumeOffer

    public init(offer: ResumeOffer) { self.offer = offer }

    public var body: some View {
        if offer.isOpen {
            Color.clear
                .contentShape(Rectangle())
                .accessibilityHidden(true)
                .overlay(alignment: .top) { ResumeSheet(offer: offer).padding(.top, Metrics.NewSession.top) }
        }
    }
}

/// One tick box per parked session, then Not now and Resume.
struct ResumeSheet: View {
    let offer: ResumeOffer

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.NewSession.spacing) {
            Text(offer.title)
                .haloFont(.ui(TypeScale.title, .semibold))
                .foregroundStyle(Tokens.Text.primary.ink)
                .accessibilityAddTraits(.isHeader)
            Text("These sessions ran the last time Halo was open.")
                .haloFont(.ui(TypeScale.caption, .regular))
                .foregroundStyle(Tokens.Text.secondary.ink)
            ForEach(offer.rows) { row in
                ParkedRowView(row: row, isOn: offer.ticked.contains(row.id)) { offer.toggle(row.id) }
            }
            HStack(spacing: Metrics.Card.buttonSpacing) {
                Spacer(minLength: 0)
                SheetControl(title: "Not now", help: "Leave these sessions as they are") { offer.notNow() }
                SheetControl(title: "Resume", primary: true, help: "Resume the ticked sessions") { offer.resume() }
                    .disabled(offer.ticked.isEmpty)
            }
        }
        .padding(Metrics.NewSession.padding)
        .frame(width: Metrics.NewSession.width)
        .haloGlass(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

struct ParkedRowView: View {
    let row: ParkedRow
    let isOn: Bool
    let toggle: @MainActor () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Metrics.NewSession.fieldPadding) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle((isOn ? Tokens.accent : Tokens.Text.secondary).ink)
                Text(row.name).foregroundStyle(Tokens.Text.primary.ink).lineLimit(1)
                Spacer(minLength: Metrics.NewSession.fieldPadding)
                Text(row.isHidden ? "\(row.project), hidden" : row.project)
                    .foregroundStyle(Tokens.Text.secondary.ink)
                    .lineLimit(1)
            }
            .haloFont(.ui(TypeScale.body, .regular))
            .frame(minHeight: Metrics.hitArea)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(row.name), \(row.project)\(row.isHidden ? ", hidden" : "")")
        .accessibilityValue(isOn ? "ticked" : "not ticked")
        .accessibilityAddTraits(.isToggle)
    }
}
