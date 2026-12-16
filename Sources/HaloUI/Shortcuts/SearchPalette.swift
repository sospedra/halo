import HaloKit
import SwiftUI

/// One result of the search palette (K1) or the project filter (K5).
public enum PaletteItem: Identifiable, Sendable, Hashable {
    case node(NodeID, title: String, detail: String)
    case command(KeyCommand)
    case project(ProjectID, title: String)
    /// Clears the project filter, so every project shows again.
    case allProjects
    /// Opens the new session sheet. It has no key of its own.
    case newSession

    public var id: String {
        switch self {
        case .node(let id, _, _): "node/\(id.raw)"
        case .command(let command): "command/\(command.rawValue)"
        case .project(let id, _): "project/\(id.raw)"
        case .allProjects: "projects"
        case .newSession: "newSession"
        }
    }
}

/// What the palette lists for a query. Pure, so tests read the same list the palette draws.
public enum PaletteModel {
    /// The title of the command that opens the new session sheet, in the palette and the File menu.
    public static let newSessionTitle = "New session…"
    /// The palette also finds New session by these words.
    static let newSessionWords = [newSessionTitle, "Start a session"]

    /// K1: nodes by name, project or folder, then the commands whose title matches.
    public static func search(_ query: String, in world: World) -> [PaletteItem] {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        let nodes = world.nodes.values.filter { matches($0, wanted) }.sorted(by: before).map(item)
        let commands = wanted.isEmpty ? [] : KeyCommand.allCases
            .filter { $0 != .search && $0.title.localizedCaseInsensitiveContains(wanted) }
            .map(PaletteItem.command)
        let starts = newSessionWords.contains { !wanted.isEmpty && $0.localizedCaseInsensitiveContains(wanted) }
        return Array((nodes + (starts ? [.newSession] : []) + commands).prefix(ShortcutMetrics.paletteRows))
    }

    /// K5: the projects of the World by name. While a filter shows one project, All projects comes first.
    public static func projects(_ query: String, in world: World, filtered: ProjectID? = nil) -> [PaletteItem] {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        let projects = Set(world.nodes.values.map(\.project)).filter { !$0.raw.isEmpty }
        let clear: [PaletteItem] = filtered == nil ? [] : [.allProjects]
        return (clear + projects.map { PaletteItem.project($0, title: PageText.projectName($0)) }.sorted { title($0) < title($1) })
            .filter { wanted.isEmpty || title($0).localizedCaseInsensitiveContains(wanted) }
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
        case .allProjects: "All projects"
        case .newSession: newSessionTitle
        }
    }
}

/// The glass palette of K1 and K5: a search field and the results. ↑ and ↓ move, ↩ picks, esc closes.
public struct SearchPalette: View {
    public enum Mode: Sendable { case search, filter }

    let mode: Mode
    let world: World
    let filtered: ProjectID?
    let pick: @MainActor (PaletteItem) -> Void
    @Environment(\.keyMap) private var keyMap
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    /// `filtered` is the project the filter shows now, if any.
    public init(mode: Mode, world: World, filtered: ProjectID? = nil, pick: @escaping @MainActor (PaletteItem) -> Void) {
        self.mode = mode
        self.world = world
        self.filtered = filtered
        self.pick = pick
    }

    private var items: [PaletteItem] {
        mode == .search ? PaletteModel.search(query, in: world) : PaletteModel.projects(query, in: world, filtered: filtered)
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
            TextField(mode == .search ? "Search nodes, projects, folders and commands" : "Filter by project", text: $query, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1)
                .padding(.vertical, (Metrics.hitArea - TypeScale.title) / 2)
                .contentShape(Rectangle())
                .accessibilityLabel(mode == .search ? "Search" : "Filter by project")
                .focused($focused)
                .onSubmit { if items.indices.contains(selected) { pick(items[selected]) } }
                .onKeyPress(.downArrow) { move(1, in: items) }
                .onKeyPress(.upArrow) { move(-1, in: items) }
        }
        .haloFont(.ui(TypeScale.title, .regular))
        .foregroundStyle(Tokens.Text.primary.ink)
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
            Image(systemName: symbol).foregroundStyle(Tokens.Text.secondary.ink)
            Text(title).foregroundStyle(Tokens.Text.primary.ink)
            if let detail { Text(detail).foregroundStyle(Tokens.Text.tertiary.ink) }
            Spacer(minLength: 0)
            if case .command(let command) = item { KeyCaps(caps: [keyMap.chord(command).caps]) }
        }
        .haloFont(.ui(TypeScale.body, .regular))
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
        case .allProjects: "square.stack.3d.up"
        case .newSession: "plus.circle"
        }
    }
}
