import HaloKit
import SwiftUI

/// The Settings window: a sidebar with a search field and the ten panes, and the rows of the chosen pane.
public struct SettingsView: View {
    @Bindable var store: SettingsStore

    public init(store: SettingsStore) {
        self.store = store
    }

    public var body: some View {
        NavigationSplitView {
            List(store.panes, selection: selection) { pane in
                Label { Text(pane.title) } icon: { PaneIcon(pane: pane) }
                    .tag(pane)
            }
            .navigationSplitViewColumnWidth(SettingsMetrics.sidebarWidth)
        } detail: {
            SettingsPaneView(store: store, pane: shown)
        }
        .searchable(text: $store.query, placement: .sidebar, prompt: "Search")
        .frame(minWidth: SettingsMetrics.window.width, minHeight: SettingsMetrics.window.height)
        .environment(\.keyMap, store.keyMap)
    }

    /// The chosen pane, or the first pane with a match while the search field holds text.
    private var shown: SettingsPane {
        store.panes.contains(store.pane) ? store.pane : store.panes.first ?? store.pane
    }

    private var selection: Binding<SettingsPane?> {
        Binding(get: { shown }, set: { if let pane = $0 { store.pane = pane } })
    }
}

/// A pane's symbol on its colored tile.
struct PaneIcon: View {
    let pane: SettingsPane

    var body: some View {
        Image(systemName: pane.symbol)
            .font(TextStyle.ui(TypeScale.caption, .bold).font)
            .foregroundStyle(Tokens.Text.primary.color)
            .frame(width: SettingsMetrics.icon, height: SettingsMetrics.icon)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.iconRadius, style: .continuous).fill(pane.tint.color))
    }
}

/// The rows of one pane in grouped sections, as a standard macOS settings pane draws them.
struct SettingsPaneView: View {
    let store: SettingsStore
    let pane: SettingsPane

    var body: some View {
        Form {
            if pane == .notifications, store.agentOwnsNotices { Section { OwnerCallout() } }
            ForEach(Self.sections(SettingsTable.rows(of: pane, matching: store.query)), id: \.title) { section in
                Section(section.title) {
                    ForEach(section.rows) { SettingRowView(store: store, row: $0) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(pane.title)
    }

    /// Rows in runs of the same section, in table order.
    static func sections(_ rows: [SettingRow]) -> [(title: String, rows: [SettingRow])] {
        rows.reduce(into: []) { result, row in
            if result.last?.title == row.section {
                result[result.count - 1].rows.append(row)
            } else {
                result.append((row.section, [row]))
            }
        }
    }
}

/// Chart 8's callout: Claude Code posts its own notices, so Halo posts none.
struct OwnerCallout: View {
    var body: some View {
        Label {
            Text("Claude Code notifies for now, so Halo posts no notice. Choose Halo to move its notices here.")
        } icon: {
            Image(systemName: "bell.badge").foregroundStyle(Tokens.State.needsYou.color)
        }
    }
}

/// A row's title, with its detail under it.
struct RowLabel: View {
    let row: SettingRow

    var body: some View {
        VStack(alignment: .leading) {
            Text(row.title)
            if let detail = row.detail {
                Text(detail).font(TextStyle.ui(TypeScale.caption, .regular).font).foregroundStyle(Tokens.Text.secondary.color)
            }
        }
    }
}
