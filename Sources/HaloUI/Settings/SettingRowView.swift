import AppKit
import HaloKit
import SwiftUI

/// One row of a pane, drawn by its control. Every change goes through the store as `Intent.set`.
struct SettingRowView: View {
    let store: SettingsStore
    let row: SettingRow

    var body: some View {
        switch row.control {
        case .toggle: Toggle(isOn: store.bool(row)) { RowLabel(row: row) }.accessibilityLabel(row.title)
        case .segments(let options): choice(options).pickerStyle(.segmented)
        case .menu(let options): choice(options).pickerStyle(.menu)
        case .slider(let spec): SliderRow(store: store, row: row, spec: spec)
        case .time: choice(Self.hours).pickerStyle(.menu)
        case .number: NumberRow(store: store, row: row)
        case .folder: FolderRow(store: store, row: row)
        case .patterns: PatternsRow(store: store, row: row)
        default: OtherRow(store: store, row: row)
        }
    }

    private func choice(_ options: [SettingOption]) -> some View {
        Picker(selection: store.choice(row)) {
            ForEach(options, id: \.self) { Text($0.title).tag($0.value) }
        } label: {
            RowLabel(row: row)
        }
        .accessibilityLabel(row.title)
    }

    /// Off, or each hour of the day, for the daily summary.
    static let hours: [SettingOption] = [SettingOption("off", "Off")]
        + SettingsMetrics.summaryHours.map { hour in
            let text = String(format: "%02d:00", hour)
            return SettingOption(text, text)
        }
}

/// The rows that hold no value of their own, or a list.
struct OtherRow: View {
    let store: SettingsStore
    let row: SettingRow

    var body: some View {
        switch row.control {
        case .buttons(let buttons): ButtonsRow(store: store, row: row, buttons: buttons)
        case .keys(let id): KeyRowView(store: store, row: KeyRow.row(id))
        case .resetKeys:
            LabeledContent {
                Button("Reset all") { store.resetShortcuts() }.disabled(store.keyMap.remapped.isEmpty)
            } label: { RowLabel(row: row) }
        case .muted: MutedList(store: store, row: row)
        case .hidden: HiddenList(store: store, row: row)
        case .builtInRules: BuiltInRules(row: row)
        case .accessibilityLink:
            LabeledContent {
                Link(destination: Self.accessibility) { Text("Accessibility Settings…").hitArea() }
            } label: { RowLabel(row: row) }
        default: RowLabel(row: row)
        }
    }

    static let accessibility = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?Display")
        ?? URL(fileURLWithPath: "/System/Applications/System Settings.app")
}

/// A slider shows its value at once, and sends it when the drag ends.
struct SliderRow: View {
    let store: SettingsStore
    let row: SettingRow
    let spec: SliderSpec
    @State private var value: Double?

    var body: some View {
        LabeledContent {
            HStack {
                Text(spec.low)
                slider.frame(width: SettingsMetrics.sliderWidth).hitArea().accessibilityLabel(row.title)
                Text(spec.high)
            }
            .haloFont(.ui(TypeScale.caption, .regular))
            .foregroundStyle(Tokens.Text.secondary.color)
        } label: { RowLabel(row: row) }
    }

    private var binding: Binding<Double> {
        Binding(get: { value ?? store.number(row) }, set: { value = $0 })
    }

    @ViewBuilder private var slider: some View {
        if let step = spec.step {
            Slider(value: binding, in: spec.range, step: step, onEditingChanged: commit)
        } else {
            Slider(value: binding, in: spec.range, onEditingChanged: commit)
        }
    }

    private func commit(_ editing: Bool) {
        guard !editing, let value else { return }
        store.set(row.id, .number(value))
        self.value = nil
    }
}

/// The port: a number, sent on Return. The field takes digits only.
struct NumberRow: View {
    let store: SettingsStore
    let row: SettingRow
    @State private var draft: String?

    var body: some View {
        LabeledContent {
            TextField(row.title, text: binding, axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.plain)
                .foregroundStyle(Tokens.Text.primary.ink)
                .lineLimit(1)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, SettingsMetrics.recorderSpacing)
                .padding(.vertical, (Metrics.hitArea - TypeScale.body) / 2)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Tokens.hairline.color))
                .contentShape(Rectangle())
                .accessibilityLabel(row.title)
                .frame(width: SettingsMetrics.numberWidth)
                .onSubmit(commit)
        } label: { RowLabel(row: row) }
    }

    private var binding: Binding<String> {
        Binding(get: { draft ?? String(Int(store.number(row))) }, set: { draft = $0.filter(\.isNumber) })
    }

    private func commit() {
        guard let draft, let number = Int(draft) else { return }
        store.set(row.id, .number(Double(number)))
        self.draft = nil
    }
}

/// The folder new sessions start in: the last used one, or a chosen one.
struct FolderRow: View {
    let store: SettingsStore
    let row: SettingRow

    var body: some View {
        let path = store.text(row).wrappedValue
        LabeledContent {
            HStack {
                Text(path.isEmpty ? "Last used" : (path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                Button("Choose…", action: choose)
                if !path.isEmpty { Button("Use last used") { store.set(row.id, .text("")) } }
            }
        } label: { RowLabel(row: row) }
    }

    private func choose() {
        guard let path = FolderPicker.choose(from: store.text(row).wrappedValue) else { return }
        store.set(row.id, .text(path))
    }
}

/// Custom risk patterns, one per line, saved with Save.
struct PatternsRow: View {
    let store: SettingsStore
    let row: SettingRow
    @State private var draft: String?

    var body: some View {
        let saved = store.text(row).wrappedValue
        VStack(alignment: .leading) {
            RowLabel(row: row)
            TextEditor(text: Binding(get: { draft ?? saved }, set: { draft = $0 }))
                .haloFont(.mono(TypeScale.body, .regular))
                .frame(height: SettingsMetrics.patternsHeight)
                .accessibilityLabel(row.title)
            HStack {
                Spacer()
                Button("Save") {
                    store.set(row.id, .text(draft ?? saved))
                    draft = nil
                }
                .disabled((draft ?? saved) == saved)
            }
        }
    }
}

/// Buttons such as Check now. A button that loses data asks first.
struct ButtonsRow: View {
    let store: SettingsStore
    let row: SettingRow
    let buttons: [SettingButton]
    @State private var asking: SettingButton?

    var body: some View {
        LabeledContent {
            HStack {
                ForEach(buttons, id: \.self) { button in
                    Button(button.title) { button.confirms ? (asking = button) : store.press(button) }
                }
            }
        } label: { RowLabel(row: row) }
        .confirmationDialog(asking?.title ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            if let button = asking { Button(button.title, role: .destructive) { store.press(button) } }
        } message: {
            Text("Halo cannot undo this.")
        }
    }
}

/// The muted nodes and projects, each with Unmute.
struct MutedList: View {
    let store: SettingsStore
    let row: SettingRow

    var body: some View {
        if store.muted.isEmpty {
            LabeledContent { Text("None") } label: { RowLabel(row: row) }
        } else {
            RowLabel(row: row)
            ForEach(store.muted) { muted in
                LabeledContent(muted.title) { Button("Unmute") { store.unmute(muted.target) } }
            }
        }
    }
}

/// The hidden sessions and projects, each with Unhide. With none, one plain line says so.
struct HiddenList: View {
    let store: SettingsStore
    let row: SettingRow

    static let none = "Nothing is hidden"

    var body: some View {
        if store.hidden.isEmpty {
            LabeledContent { Text(Self.none) } label: { RowLabel(row: row) }
        } else {
            RowLabel(row: row)
            ForEach(store.hidden) { hidden in
                LabeledContent(hidden.title) { Button("Unhide") { store.unhide(hidden.target) } }
            }
        }
    }
}

/// The risk rules Halo always applies, read-only.
struct BuiltInRules: View {
    let row: SettingRow

    var body: some View {
        DisclosureGroup {
            ForEach(SettingsTable.builtInRules, id: \.self) { rule in
                Label(rule, systemImage: "exclamationmark.triangle").foregroundStyle(Tokens.Text.secondary.color)
            }
        } label: { RowLabel(row: row) }
    }
}
