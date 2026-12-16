import AppKit
import KeyboardShortcuts
import SwiftUI

/// A row of Settings › Shortcuts: the row's title, a recorder per key, and the clash when there is one.
struct KeyRowView: View {
    let store: SettingsStore
    let row: KeyRow?

    var body: some View {
        if let row {
            LabeledContent {
                HStack(spacing: SettingsMetrics.recorderSpacing) {
                    ForEach(row.commands) { command in
                        KeyRecorder(chord: store.keyMap.chord(command), clashes: !store.keyMap.conflicts(of: command).isEmpty) {
                            store.bind($0, to: command)
                        }
                        .help(command.title)
                    }
                }
            } label: {
                VStack(alignment: .leading) {
                    Text(row.title)
                    if let clash = clash(row) { Text(clash).foregroundStyle(Tokens.Keys.conflict.color) }
                    if row.group == .anyApp { Text("Works from any app") }
                }
            }
        }
    }

    /// "Same key as Graph", naming each command that shares a key of the row.
    private func clash(_ row: KeyRow) -> String? {
        let others = row.commands.flatMap(store.keyMap.conflicts).map(\.title)
        return others.isEmpty ? nil : "Same key as " + others.joined(separator: ", ")
    }
}

/// A recorder: click it, then press the new key. Esc alone cancels.
public struct KeyRecorder: View {
    let chord: KeyChord
    let clashes: Bool
    let record: @MainActor (KeyChord) -> Void
    @State private var recording = false

    public init(chord: KeyChord, clashes: Bool, record: @escaping @MainActor (KeyChord) -> Void) {
        self.chord = chord
        self.clashes = clashes
        self.record = record
    }

    public var body: some View {
        Button { recording = true } label: {
            Text(recording ? "Type a key" : chord.text)
                .frame(minWidth: SettingsMetrics.recorderWidth)
                .foregroundStyle(clashes ? Tokens.Keys.conflict.color : Tokens.Text.primary.color)
        }
        .buttonStyle(.bordered)
        .background(RecorderCatcher(recording: $recording, record: record))
        .accessibilityLabel(recording ? "Type a key" : "Key \(chord.text)")
    }
}

/// Holds the keyboard while a recorder records.
struct RecorderCatcher: NSViewRepresentable {
    @Binding var recording: Bool
    let record: @MainActor (KeyChord) -> Void

    func makeNSView(context: Context) -> RecorderView { RecorderView() }

    func updateNSView(_ view: RecorderView, context: Context) {
        view.onChord = record
        view.onEnd = { recording = false }
        if recording { view.start() } else { view.cancel() }
    }
}

/// The view that takes one key for a recorder. It pauses the keys of any app while it records,
/// so ⌥⌘H can be recorded too.
public final class RecorderView: NSView {
    public var onChord: @MainActor (KeyChord) -> Void = { _ in }
    public var onEnd: @MainActor () -> Void = {}
    public private(set) var isRecording = false

    override public var acceptsFirstResponder: Bool { isRecording }

    public func start() {
        guard !isRecording else { return }
        isRecording = true
        KeyboardShortcuts.isEnabled = false
        window?.makeFirstResponder(self)
    }

    public func stop() {
        guard isRecording else { return }
        end(tell: true)
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    /// Stops because the recorder's own state said so, so it is not told again.
    func cancel() {
        guard isRecording else { return }
        end(tell: false)
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    /// Takes one key event. Esc alone cancels. True when the recorder used the event.
    @discardableResult
    public func capture(_ event: NSEvent) -> Bool {
        guard isRecording, let chord = KeyChord(event: event) else { return false }
        if chord != KeyChord(KeyNames.escape, []) { onChord(chord) }
        stop()
        return true
    }

    override public func keyDown(with event: NSEvent) {
        if !capture(event) { super.keyDown(with: event) }
    }

    /// The window offers ⌘ keys to every view before the menus. Only the recording view takes them.
    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        window?.firstResponder === self && capture(event)
    }

    override public func resignFirstResponder() -> Bool {
        if isRecording { end(tell: true) }
        return true
    }

    private func end(tell: Bool) {
        isRecording = false
        KeyboardShortcuts.isEnabled = true
        if tell { onEnd() }
    }
}
