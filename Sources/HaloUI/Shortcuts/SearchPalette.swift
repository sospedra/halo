import HaloKit
import SwiftUI

/// One result of the search palette (K1) or the project filter (K5).
public enum PaletteItem: Identifiable, Sendable, Hashable {
    case node(NodeID, title: String, detail: String)
    case command(KeyCommand)
    case project(ProjectID, title: String)

    public var id: String {
        switch self {
        case .node(let id, _, _): "node/\(id.raw)"
        case .command(let command): "command/\(command.rawValue)"
        case .project(let id, _): "project/\(id.raw)"
        }
    }
}

/// What the palette lists for a query. Pure, so tests read the same list the palette draws.
public enum PaletteModel {
    /// K1: nodes by name, project or folder, then the commands whose title matches.
    public static func search(_ query: String, in world: World) -> [PaletteItem] {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        let nodes = world.nodes.values.filter { matches($0, wanted) }.sorted(by: before).map(item)
        let commands = wanted.isEmpty ? [] : KeyCommand.allCases
            .filter { $0 != .search && $0.title.localizedCaseInsensitiveContains(wanted) }
            .map(PaletteItem.command)
        return Array((nodes + commands).prefix(ShortcutMetrics.paletteRows))
    }

    /// K5: the projects of the World by name.
    public static func projects(_ query: String, in world: World) -> [PaletteItem] {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        let projects = Set(world.nodes.values.map(\.project)).filter { !$0.raw.isEmpty }
        return projects.map { PaletteItem.project($0, title: PageText.projectName($0)) }
            .filter { wanted.isEmpty || title($0).localizedCaseInsensitiveContains(wanted) }
            .sorted { title($0) < title($1) }
    }

    static func matches(_ node: Node, _ wanted: String) -> Bool {
        guard !wanted.isEmpty else { return node.kind == .session }
        let texts = [node.name, PageText.projectName(node.project), node.facts.folder ?? node.project.raw]
        return texts.contains { $0.localizedCaseInsensitiveContains(wanted) }
    }

    /// Sessions first, then by name.
    static func before(_ first: Node, _ second: Node) -> Bool {
        let ranks = (first.kind == .session ? 0 : 1, second.kind == .session ? 0 : 1)
        return ranks.0 != ranks.1 ? ranks.0 < ranks.1 : first.name.localizedCompare(second.name) == .orderedAscending
    }

    static func item(_ node: Node) -> PaletteItem {
        .node(node.id, title: node.name, detail: PageText.projectName(node.project))
    }

    static func title(_ item: PaletteItem) -> String {
        switch item {
        case .node(_, let title, _), .project(_, let title): title
        case .command(let command): command.title
        }
    }
}

/// The glass palette of K1 and K5: a search field and the results. ↑ and ↓ move, ↩ picks, esc closes.
public struct SearchPalette: View {
    public enum Mode: Sendable { case search, filter }

    let mode: Mode
    let world: World
    let pick: @MainActor (PaletteItem) -> Void
    @Environment(\.keyMap) private var keyMap
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    public init(mode: Mode, world: World, pick: @escaping @MainActor (PaletteItem) -> Void) {
        self.mode = mode
        self.world = world
        self.pick = pick
    }

    private var items: [PaletteItem] {
        mode == .search ? PaletteModel.search(query, in: world) : PaletteModel.projects(query, in: world)
    }

    public var body: some View {
        let items = items
        VStack(alignment: .leading, spacing: ShortcutMetrics.capSpacing) {
            field(items)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { pick(item) } label: { PaletteRow(item: item, selected: index == selected) }
                    .buttonStyle(.plain)
            }
        }
        .padding(ShortcutMetrics.capPadding * 2)
        .frame(width: ShortcutMetrics.paletteWidth)
        .haloGlass(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selected = 0 }
    }

    private func field(_ items: [PaletteItem]) -> some View {
        HStack(spacing: ShortcutMetrics.capPadding) {
            Image(systemName: mode == .search ? "magnifyingglass" : "line.3.horizontal.decrease.circle")
            TextField(mode == .search ? "Search nodes, projects, folders and commands" : "Filter by project", text: $query)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { if items.indices.contains(selected) { pick(items[selected]) } }
                .onKeyPress(.downArrow) { move(1, in: items) }
                .onKeyPress(.upArrow) { move(-1, in: items) }
        }
        .font(TextStyle.ui(TypeScale.title, .regular).font)
        .foregroundStyle(Tokens.Text.primary.color)
        .frame(height: ShortcutMetrics.paletteRowHeight)
        .padding(.horizontal, ShortcutMetrics.capPadding)
    }

    private func move(_ offset: Int, in items: [PaletteItem]) -> KeyPress.Result {
        guard !items.isEmpty else { return .handled }
        selected = (selected + offset + items.count) % items.count
        return .handled
    }
}

struct PaletteRow: View {
    let item: PaletteItem
    let selected: Bool
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        HStack(spacing: ShortcutMetrics.capPadding) {
            Image(systemName: symbol).foregroundStyle(Tokens.Text.secondary.color)
            Text(title).foregroundStyle(Tokens.Text.primary.color)
            if let detail { Text(detail).foregroundStyle(Tokens.Text.tertiary.color) }
            Spacer(minLength: 0)
            if case .command(let command) = item { KeyCaps(caps: [keyMap.chord(command).caps]) }
        }
        .font(TextStyle.ui(TypeScale.body, .regular).font)
        .padding(.horizontal, ShortcutMetrics.capPadding)
        .frame(height: ShortcutMetrics.paletteRowHeight)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(Tokens.Keys.selected.color.opacity(selected ? 1 : 0)))
        .contentShape(Rectangle())
    }

    private var title: String { PaletteModel.title(item) }

    private var detail: String? {
        guard case .node(_, _, let detail) = item else { return nil }
        return detail
    }

    private var symbol: String {
        switch item {
        case .node: "circle.circle"
        case .command: "command"
        case .project: "folder"
        }
    }
}
