import AppKit
import HaloUI

/// The window's keys as chords of the KeyMap, such as "⌘K", "⇧⇥" or "esc".
/// Scrolls and pinches on the graph tell chart 12 that the person moved the camera.
/// In any window of Halo, a text field with focus takes K9 to K11 before the menus can (TextFieldKeys).
@MainActor final class WindowKeys {
    private var monitor: Any?

    /// Watches the events of Halo's windows. A key Halo uses goes no further.
    func install(_ shell: Shell) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .magnify]) { [weak shell] event in
            guard let shell else { return event }
            let ours = event.window != nil && event.window === shell.window
            let used = ours ? Self.route(event, shell) : Self.typeElsewhere(event, shell)
            return used ? nil : event
        }
    }

    private static func route(_ event: NSEvent, _ shell: Shell) -> Bool {
        guard event.type == .keyDown else {
            if overGraph(event) { shell.handle(.camera) }
            return false
        }
        guard let chord = KeyChord(event: event) else { return false }
        let outcome = shell.press(chord, typing: event.window?.firstResponder is NSText)
        if outcome == .text, let window = event.window { TextFieldKeys.type(event, in: window) }
        return outcome != .unused
    }

    /// Settings, the request panel and the other windows have no composer, so K9 to K11 always go to their text field.
    private static func typeElsewhere(_ event: NSEvent, _ shell: Shell) -> Bool {
        guard event.type == .keyDown, let window = event.window, window.firstResponder is NSText,
              let chord = KeyChord(event: event),
              let command = shell.settings.keyMap.command(for: chord, in: .graph),
              TextFieldKeys.takes(command, composing: false) else { return false }
        TextFieldKeys.type(event, in: window)
        return true
    }

    /// A scroll over the inspector scrolls its content, not the camera.
    private static func overGraph(_ event: NSEvent) -> Bool {
        event.window?.contentView?.hitTest(event.locationInWindow) is GraphSKView
    }
}
