import AppKit

/// The keys a text field with focus takes from K9 to K11: the K1 palette, the K5 filter, the deny message,
/// the new session sheet and the settings search. There ⌘⌫ edits and ⌘↩ submits the field, and no request
/// is answered. The composer keeps one exception (§ Keyboard): ⌘↩ allows the pending request of its session.
public enum TextFieldKeys {
    public static func takes(_ command: KeyCommand, composing: Bool) -> Bool {
        command.spec.target == .permission && !(composing && command == .allow)
    }

    /// Hands a key to the window's text field, past the menus, whose Allow, Always allow and Deny items would
    /// answer a request. ↩ with modifiers reaches the field as a plain ↩, so it submits.
    @MainActor public static func type(_ event: NSEvent, in window: NSWindow) {
        window.sendEvent(submitting(event) ?? event)
    }

    static func submitting(_ event: NSEvent) -> NSEvent? {
        guard KeyChord(event: event)?.key == KeyNames.enter else { return nil }
        return NSEvent.keyEvent(
            with: .keyDown, location: event.locationInWindow, modifierFlags: [], timestamp: event.timestamp,
            windowNumber: event.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: event.isARepeat, keyCode: event.keyCode
        )
    }
}
