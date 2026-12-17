import Foundation

/// The sizes of the inspector panel. The panel draws with the radii, type and tokens of the design system;
/// these are the measures only the inspector has.
public enum InspectorMetrics {
    /// § Screens › Inspector: it opens at 420 pt and resizes from 360 to 640 pt.
    public static let width: CGFloat = 420
    public static let widthRange: ClosedRange<CGFloat> = 360...640

    /// The space between the panel and the window edges.
    public static let margin: CGFloat = 12
    /// The inner padding of the panel and its sections.
    public static let padding: CGFloat = 16
    /// The gap between items of a row, and between rows of a list.
    public static let gap: CGFloat = 8
    /// The smaller gap inside one item, such as between a label and its value.
    public static let tightGap: CGFloat = 4
    /// The node glyph beside the name.
    public static let glyph: CGFloat = 28
    /// A header button: back, forward, close. It is the hit area, 28 pt.
    public static let button: CGFloat = 28
    /// The grab area of the resize edge.
    public static let resizeHandle: CGFloat = 6
    /// The narrowest column of the summary strip.
    public static let summaryColumn: CGFloat = 84
    /// The height of the context bar in the summary strip.
    public static let meterHeight: CGFloat = 4
    /// The token chart of the Usage tab.
    public static let chartHeight: CGFloat = 140
    /// A transcript row never draws narrower than this.
    public static let minimumRowWidth: CGFloat = 200
    /// The composer grows to this many lines, then scrolls.
    public static let composerLines = 6
    /// Chips the Used by row shows.
    public static let usedByChips = 3
    /// Rows the @ typeahead shows.
    public static let typeaheadRows = 8
    /// Items of one transcript page.
    public static let transcriptPage = 50
    /// The chat reads back until it has this many rows to show, about two panels of messages.
    public static let transcriptFill = 20
    /// The pages one read back takes at most. A scroll to the top reads on.
    public static let transcriptFillPages = 40
    /// A guess at one line of a transcript row, and at one character of it, for rows not measured yet.
    public static let rowLine: CGFloat = 18
    public static let rowCharacter: CGFloat = 7
    /// The lines a thinking row shows.
    public static let thinkingLines = 4
    /// The row views the transcript keeps. Rows off screen beyond this count are built again when they come back.
    public static let transcriptCells = 80
    /// The passes one settle of the transcript takes at most. Each measures the rows that came into reach.
    public static let transcriptSettlePasses = 8
    /// The Activity tab reads this far back.
    public static let activityWindow: TimeInterval = 24 * 3_600

    /// The width a drag or a stored value asks for, held in range.
    public static func clamp(_ width: CGFloat) -> CGFloat {
        min(max(width, widthRange.lowerBound), widthRange.upperBound)
    }
}
