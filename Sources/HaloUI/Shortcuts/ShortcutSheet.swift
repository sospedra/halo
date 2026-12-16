import SwiftUI

/// One row of the shortcuts sheet: a row of the Keyboard table with its keys as the person set them.
public struct SheetRow: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    /// Each chord as key caps. Chords that share their modifiers share one list: ⇧ ← →.
    public let caps: [[String]]
    /// True when one of the row's keys clashes with another command.
    public let conflicted: Bool
}

public struct SheetGroup: Identifiable, Sendable, Hashable {
    public let group: KeyGroup
    public let rows: [SheetRow]
    public var id: KeyGroup { group }
}

/// What the sheet lists: every row of the Keyboard table by group, filtered by the search field.
public enum ShortcutSheetModel {
    public static func groups(_ keyMap: KeyMap, query: String = "") -> [SheetGroup] {
        let rows = KeyRow.all.filter { matches($0, keyMap, query) }
        return KeyGroup.allCases.map { group in
            SheetGroup(group: group, rows: rows.filter { $0.group == group }.map { row($0, keyMap) })
        }
    }

    public static func row(_ row: KeyRow, _ keyMap: KeyMap) -> SheetRow {
        let conflicted = keyMap.conflicted
        return SheetRow(
            id: row.id, title: row.title, caps: caps(row.commands.map(keyMap.chord)),
            conflicted: row.commands.contains(where: conflicted.contains)
        )
    }

    /// Chords with the same modifiers draw the modifiers once: ← → ↑ ↓, ⌘ + −, ⇧ ← →.
    public static func caps(_ chords: [KeyChord]) -> [[String]] {
        guard let first = chords.first, chords.count > 1, chords.allSatisfy({ $0.modifiers == first.modifiers }) else {
            return chords.map(\.caps)
        }
        return [first.marks + chords.map(\.key)]
    }

    /// A row matches by its title, the title of one of its commands, or one of its keys.
    static func matches(_ row: KeyRow, _ keyMap: KeyMap, _ query: String) -> Bool {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return true }
        let texts = [row.title] + row.commands.flatMap { [$0.title, keyMap.label($0)] }
        return texts.contains { $0.localizedCaseInsensitiveContains(wanted) }
    }

    /// The note under From any app, with the key that allows a risky request.
    public static func note(_ keyMap: KeyMap) -> String {
        "Allow is never the default key for risky commands such as rm -rf or git push --force. "
            + "Those need \(keyMap.label(.allowAlways)) or a click."
    }
}

/// The shortcuts sheet (K22): every key by group, with the current keys, a search field and Customize.
public struct ShortcutSheet: View {
    let close: @MainActor () -> Void
    let customize: @MainActor () -> Void
    @Environment(\.keyMap) private var keyMap
    @State private var query = ""
    @FocusState private var searching: Bool

    public init(close: @escaping @MainActor () -> Void, customize: @escaping @MainActor () -> Void) {
        self.close = close
        self.customize = customize
    }

    public var body: some View {
        let groups = ShortcutSheetModel.groups(keyMap, query: query)
        VStack(alignment: .leading, spacing: ShortcutMetrics.groupSpacing) {
            header
            columns(groups.filter { [.navigate, .act, .view].contains($0.group) }, note: false)
            Rectangle().fill(Tokens.hairline.color).frame(height: Metrics.hairlineWidth)
            columns(groups.filter { [.history, .anyApp].contains($0.group) }, note: true)
        }
        .padding(ShortcutMetrics.sheetPadding)
        .frame(width: ShortcutMetrics.sheetWidth)
        .haloGlass(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard shortcuts")
        .onAppear { searching = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: ShortcutMetrics.chordSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: ShortcutMetrics.chordSpacing) {
                Text("Keyboard shortcuts").haloFont(.ui(TypeScale.headline, .bold))
                    .foregroundStyle(Tokens.Text.primary.ink)
                Text("Every action in Halo has a key. Change any of them in Settings › Shortcuts.")
                    .haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
                Spacer(minLength: ShortcutMetrics.chordSpacing)
                Button(action: close) {
                    HStack(spacing: ShortcutMetrics.capSpacing) {
                        KeyCaps(caps: [keyMap.chord(.close).caps])
                        Text("close").haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
                    }
                    .hitArea()
                }
                .buttonStyle(.plain)
                .help(keyMap.tooltip(.close))
            }
            HStack(spacing: ShortcutMetrics.chordSpacing) {
                TextField("Search shortcuts", text: $query, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1)
                    .haloFont(.ui(TypeScale.body, .regular))
                    .foregroundStyle(Tokens.Text.primary.ink)
                    .padding(.horizontal, ShortcutMetrics.capPadding)
                    .padding(.vertical, (Metrics.hitArea - TypeScale.body) / 2)
                    .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Tokens.hairline.color))
                    .accessibilityLabel("Search shortcuts")
                    .frame(width: ShortcutMetrics.searchWidth)
                    .focused($searching)
                Spacer(minLength: 0)
                Button("Customize…", action: customize).controlSize(.large)
            }
        }
    }

    private func columns(_ groups: [SheetGroup], note: Bool) -> some View {
        HStack(alignment: .top, spacing: ShortcutMetrics.columnSpacing) {
            ForEach(groups) { group in
                SheetColumn(group: group).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            if note {
                Text(ShortcutSheetModel.note(keyMap))
                    .haloFont(.ui(TypeScale.body, .regular))
                    .foregroundStyle(Tokens.Text.secondary.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}

/// One group: its title in small capitals, then its rows.
struct SheetColumn: View {
    let group: SheetGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(group.group.title.uppercased())
                .haloFont(.ui(TypeScale.caption, .semibold))
                .tracking(TypeScale.projectTracking)
                .foregroundStyle(Tokens.Text.secondary.ink)
                .padding(.bottom, ShortcutMetrics.capSpacing)
            ForEach(group.rows) { row in
                HStack {
                    Text(row.title).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.primary.ink)
                    if row.conflicted {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Keys.conflict.color)
                            .accessibilityLabel("Clashes with another key")
                    }
                    Spacer(minLength: ShortcutMetrics.capSpacing)
                    KeyCaps(caps: row.caps)
                }
                .frame(height: ShortcutMetrics.rowHeight)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
            }
        }
    }
}

/// Key caps: one rounded cap per key, chords apart.
public struct KeyCaps: View {
    let caps: [[String]]

    public init(caps: [[String]]) { self.caps = caps }

    public var body: some View {
        HStack(spacing: ShortcutMetrics.chordSpacing) {
            ForEach(Array(caps.enumerated()), id: \.offset) { _, chord in
                HStack(spacing: ShortcutMetrics.capSpacing) {
                    ForEach(Array(chord.enumerated()), id: \.offset) { _, cap in KeyCapView(text: cap) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caps.map { $0.joined() }.joined(separator: ", "))
    }
}

struct KeyCapView: View {
    let text: String

    var body: some View {
        Text(text)
            .haloFont(.ui(TypeScale.caption, .medium))
            .foregroundStyle(Tokens.Text.primary.ink)
            .padding(.horizontal, ShortcutMetrics.capPadding)
            .frame(minWidth: ShortcutMetrics.capMinWidth, minHeight: ShortcutMetrics.capHeight)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius / 2, style: .continuous).fill(Tokens.Keys.capFill.color))
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.controlRadius / 2, style: .continuous)
                    .strokeBorder(Tokens.Keys.capEdge.color, lineWidth: Metrics.hairlineWidth)
            )
    }
}
