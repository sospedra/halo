import SwiftUI

extension Metrics {
    /// The new session sheet: a small glass panel under the toolbar, as wide as the request panel.
    public enum NewSession {
        public static let width = ShortcutMetrics.panelWidth
        public static let top = ShortcutMetrics.paletteTop
        public static let padding: CGFloat = 20
        /// The space between the title, the fields, the status line and the buttons.
        public static let spacing: CGFloat = 12
        /// The space inside a field, and between a symbol and its text.
        public static let fieldPadding: CGFloat = 8
        /// The prompt shows three lines, and grows to the composer's six before it scrolls.
        public static let promptLines = 3...InspectorMetrics.composerLines
        public static let buttonPadding: CGFloat = 14
    }
}

extension Tokens {
    public enum NewSession {
        /// The fill of a field, as the composer's.
        public static let field = hairline
        /// The fill of Cancel and Choose…, as a card's secondary button.
        public static let control = Card.control
        public static let start = accent
        /// A start the hub or the agent refused.
        public static let refused = State.error
        /// Start, while the form is not complete.
        public static let disabledOpacity = 0.4
    }
}
