import Foundation

// The sizes, durations and tones of the permission cards. They extend the design system's own namespaces,
// so the views read them as design tokens. The file can move into HaloUI/DesignSystem unchanged.

extension Metrics {
    public enum Card {
        /// The node card beside a node, as on the Keys board.
        public static let nodeWidth: CGFloat = 300
        /// The space between a node's hit area and its card.
        public static let nodeGap: CGFloat = 12
        public static let padding: CGFloat = 14
        public static let spacing: CGFloat = 8
        /// The space between the buttons of a row.
        public static let buttonSpacing: CGFloat = 8
        /// The space inside a code box, such as the command.
        public static let codePadding: CGFloat = 8
        /// The outline of a card that needs you.
        public static let outline: CGFloat = 1
        /// The finish dot before the session name.
        public static let dot: CGFloat = 10
        /// The tool symbol in the inspector card header.
        public static let symbol: CGFloat = 15
        /// The tallest the diff and the argument views grow before they scroll.
        public static let contentHeight: CGFloat = 240
        /// The Risky tag: its inside space.
        public static let tagPadding = (horizontal: CGFloat(6), vertical: CGFloat(2))
        /// One menu bar row.
        public static let rowSpacing: CGFloat = 6
    }
}

extension Motion {
    public enum Card {
        /// The wait time on a card counts up at this step, in seconds.
        public static let tick = 1.0
        /// A request the terminal answered first shows that for this long, in seconds.
        public static let elsewhereNote = 3.0
    }
}

extension Tokens {
    public enum Card {
        /// The outline of a card that needs you, and its wait time.
        public static let needsYou = State.needsYou
        /// The Risky tag, and lines a diff removes.
        public static let risky = State.error
        public static let added = State.portOpen
        public static let removed = State.error
        /// The fill of a code box: the command, the diff, the arguments.
        public static let code = Tone.black.opacity(0.28)
        /// The fill of a secondary button.
        public static let control = Tone.white(0.1)
        /// The fill of the main button.
        public static let primary = accent
        /// The fill of the Risky tag.
        public static let riskyFill = State.error.opacity(0.18)
        /// The key glyphs on a button, against its title.
        public static let keyOpacity = 0.7
    }
}
