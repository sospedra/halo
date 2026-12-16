import AppKit
import HaloUI

/// The window's keys as the key equivalents the charts read, such as "⌘K", "⇧⇥" or "esc".
/// Scrolls and pinches on the graph tell chart 12 that the person moved the camera.
@MainActor final class WindowKeys {
    static let special: [UInt16: String] = [
        36: UIKeys.open, 76: UIKeys.open, 53: UIKeys.escape, 49: UIKeys.space, 48: UIKeys.next,
        123: UIKeys.left, 124: UIKeys.right, 125: UIKeys.down, 126: UIKeys.up, 51: "⌫",
    ]
    static let characters: [String: String] = ["-": "−", "=": "+"]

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
        guard let key = name(event) else { return false }
        return shell.press(key, typing: event.window?.firstResponder is NSText)
    }

    /// A scroll over the inspector scrolls its content, not the camera.
    private static func overGraph(_ event: NSEvent) -> Bool {
        event.window?.contentView?.hitTest(event.locationInWindow) is GraphSKView
    }

    /// Modifiers in Apple's order, ⌃⌥⇧⌘, then the key. ⇧ shows only for keys without a shifted character.
    static func name(_ event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let base = special[event.keyCode] ?? event.charactersIgnoringModifiers.map { characters[$0] ?? $0.uppercased() }
        guard let base, !base.isEmpty else { return nil }
        let shift = flags.contains(.shift) && special[event.keyCode] != nil
        let marks = [(flags.contains(.control), "⌃"), (flags.contains(.option), "⌥"), (shift, "⇧"), (flags.contains(.command), "⌘")]
        return marks.filter(\.0).map(\.1).joined() + base
    }
}
