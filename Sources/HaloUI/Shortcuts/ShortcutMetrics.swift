import SwiftUI

/// Sizes of the shortcuts sheet, the search palette and the request panel, measured on the Shortcuts board at 1440 by 900.
public enum ShortcutMetrics {
    /// ⌘+ and ⌘− zoom by this factor.
    public static let zoomStep: CGFloat = 1.25

    public static let sheetWidth: CGFloat = 1040
    public static let sheetPadding: CGFloat = 28
    public static let columnSpacing: CGFloat = 30
    public static let rowHeight: CGFloat = 34
    public static let groupSpacing: CGFloat = 24
    public static let capHeight: CGFloat = 22
    public static let capMinWidth: CGFloat = 22
    public static let capPadding: CGFloat = 6
    public static let capSpacing: CGFloat = 4
    /// The gap between two chords of one row, such as ⇥ and ⇧⇥.
    public static let chordSpacing: CGFloat = 10
    public static let searchWidth: CGFloat = 220
    public static let noteWidth: CGFloat = 300

    public static let paletteWidth: CGFloat = 560
    public static let paletteTop: CGFloat = 96
    public static let paletteRows = 8
    public static let paletteRowHeight: CGFloat = 32

    public static let panelWidth: CGFloat = 420
}

extension Tokens {
    /// The tones of key caps and of the sheet, as on the Shortcuts board.
    public enum Keys {
        public static let capFill = Tone.white(0.1)
        public static let capEdge = Tone.white(0.16)
        /// A key that clashes with another one.
        public static let conflict = State.needsYou
        /// The selected row of the search palette.
        public static let selected = Tone.white(0.12)
    }
}
