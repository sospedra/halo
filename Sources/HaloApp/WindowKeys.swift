import AppKit
import HaloUI

/// The window's keys as chords of the KeyMap, such as "⌘K", "⇧⇥" or "esc".
/// Scrolls and pinches on the graph tell chart 12 that the person moved the camera.
@MainActor final class WindowKeys {
    private var monitor: Any?

    /// Watches the key window's events. A key Halo uses goes no further.
    func install(_ shell: Shell) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .magnify]) { [weak shell] event in
            guard let shell, event.window === shell.scene.view?.window else { return event }
            return Self.route(event, shell) ? nil : event
        }
    }

    private static func route(_ event: NSEvent, _ shell: Shell) -> Bool {
        guard event.type == .keyDown else {
            if overGraph(event) { shell.handle(.camera) }
            return false
        }
        guard let chord = KeyChord(event: event) else { return false }
        return shell.press(chord, typing: event.window?.firstResponder is NSText)
    }

    /// A scroll over the inspector scrolls its content, not the camera.
    private static func overGraph(_ event: NSEvent) -> Bool {
        event.window?.contentView?.hitTest(event.locationInWindow) is GraphSKView
    }
}
