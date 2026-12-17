import HaloKit
import SwiftUI

/// The menu bar item: the Halo mark with the count of nodes that need you.
public struct MenuBarLabel: View {
    let waiting: Int

    public init(waiting: Int) { self.waiting = waiting }

    public var body: some View {
        HStack(spacing: MenuBarMetrics.labelGap) {
            Image(systemName: "waveform.circle")
            if waiting > 0 { Text("\(waiting)") }
        }
        .accessibilityLabel(waiting > 0 ? "Halo, \(waiting) need you" : "Halo")
    }
}

/// The popover: pending permission rows, live sessions by priority, the usage windows, and Open, Settings, Quit.
public struct MenuBarContent<Requests: View>: View {
    let model: ShellModel
    let requests: Requests
    let open: @MainActor (NodeID?) -> Void
    let settings: @MainActor () -> Void
    let quit: @MainActor () -> Void

    public init(
        model: ShellModel, requests: Requests, open: @escaping @MainActor (NodeID?) -> Void,
        settings: @escaping @MainActor () -> Void, quit: @escaping @MainActor () -> Void
    ) {
        self.model = model
        self.requests = requests
        self.open = open
        self.settings = settings
        self.quit = quit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: MenuBarMetrics.gap) {
            requests
            ForEach(MenuBarList.sessions(model.facts.liveSessions, in: model.world), id: \.self) { id in
                if let node = model.world.nodes[id] {
                    SessionRow(node: node, look: model.looks.look(of: node), now: model.world.at) { open(id) }
                }
            }
            UsageCapsuleView(world: model.world)
            Divider()
            Button { open(nil) } label: { MenuItemLabel(title: "Open Halo") }
            Button(action: settings) { MenuItemLabel(title: "Settings…") }
            Button(action: quit) { MenuItemLabel(title: "Quit Halo") }
        }
        .buttonStyle(.plain)
        .padding(MenuBarMetrics.padding)
        .frame(width: MenuBarMetrics.width)
    }
}

/// The sessions the popover lists: the live ones by priority, without the hidden ones, up to eight.
public enum MenuBarList {
    public static func sessions(_ live: [NodeID], in world: World) -> [NodeID] {
        Array(live.filter { !world.isHidden($0) }.prefix(MenuBarMetrics.sessions))
    }
}

struct SessionRow: View {
    let node: Node
    let look: NodeLook
    let now: Date
    let open: () -> Void

    static let symbols: [NodeLook: (String, Tone)] = [
        .needsYou: ("hand.raised.fill", Tokens.State.needsYou), .thinking: ("waveform", Tokens.Text.primary),
        .tool: ("hammer", Tokens.Text.primary), .idle: ("circle", Tokens.State.idle), .sleeping: ("clock", Tokens.State.idle),
    ]

    var body: some View {
        Button(action: open) {
            HStack(spacing: MenuBarMetrics.labelGap) {
                let symbol = Self.symbols[look] ?? ("circle", Tokens.State.idle)
                Image(systemName: symbol.0).foregroundStyle(symbol.1.color).frame(width: MenuBarMetrics.symbol)
                Text(node.name).foregroundStyle(Tokens.Text.primary.ink)
                Spacer(minLength: 0)
                Text(Self.wait(since: node.since, now: now)).foregroundStyle(Tokens.Text.secondary.ink)
            }
            .haloFont(.ui(TypeScale.body, .regular))
            .hitArea()
        }
    }

    static func wait(since: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(since))
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 1))
    }
}

/// Open Halo, Settings and Quit: a full-width row with the hit area of a control.
struct MenuItemLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .haloFont(.ui(TypeScale.body, .regular))
            .foregroundStyle(Tokens.Text.primary.ink)
            .frame(maxWidth: .infinity, minHeight: Metrics.hitArea, alignment: .leading)
            .contentShape(Rectangle())
    }
}

public enum MenuBarMetrics {
    public static let width: CGFloat = 340
    public static let padding: CGFloat = 12
    public static let gap: CGFloat = 8
    public static let labelGap: CGFloat = 6
    public static let symbol: CGFloat = 16
    public static let sessions = 8
}
