import Foundation

/// The measures, fills and pace of the History screen (§ Screens › History), read from its board at 1440 by 900.
/// The screen draws with the radii, type and tokens of the design system. These are the measures only it has.
public enum HistoryMetrics {
    // MARK: - Layout

    /// From the window edge to the event list and the timeline panel.
    public static let margin: CGFloat = 16
    /// The timeline panel takes this share of the window height.
    public static let panelShare: CGFloat = 0.47
    /// The inner padding of the timeline panel and the event list.
    public static let padding: CGFloat = 16
    public static let gap: CGFloat = 12
    public static let tightGap: CGFloat = 6
    /// The caption of the moment, at the top left under the title capsule.
    public static let captionOrigin = CGPoint(x: 24, y: 64)
    public static let captionHeight: CGFloat = 24
    /// The camera keeps this margin around the replayed graph.
    public static let graphInset: CGFloat = 12

    // MARK: - Timeline header

    public static let playButton: CGFloat = 32
    public static let speedHeight: CGFloat = 24
    public static let speedPaddingX: CGFloat = 10
    public static let speedInset: CGFloat = 3

    // MARK: - Lanes

    /// The column of session names left of the lanes.
    public static let nameColumn: CGFloat = 168
    /// Room right of the lanes, so the last axis label stays inside the panel.
    public static let plotTrailing: CGFloat = 12
    public static let laneHeight: CGFloat = 33
    /// Many sessions share the room down to this lane height. Past it, the lanes scroll.
    public static let minimumLane: CGFloat = 20
    /// The faint band of a lane keeps this inset from its neighbors.
    public static let bandInset: CGFloat = 2
    /// A segment never draws narrower than this, so a short turn still shows.
    public static let segmentMinimum: CGFloat = 2
    /// The gap between two hours of the tokens and cost columns.
    public static let columnGap: CGFloat = 1
    public static let segmentHeight: CGFloat = 12
    public static let segmentRadius: CGFloat = 3
    /// The strip of the 5-hour window, or of tokens or cost per hour, over the lanes.
    public static let usageHeight: CGFloat = 44
    public static let axisHeight: CGFloat = 26
    public static let finishDot: CGFloat = 10
    /// A sleeping segment draws as short ticks.
    public static let tick = CGSize(width: 3, height: 8)
    public static let tickSpacing: CGFloat = 12
    public static let needsYouLine: CGFloat = 1.5
    /// The red mark of an error and the paper mark of a written file.
    public static let mark: CGFloat = 10
    public static let paper = CGSize(width: 8, height: 10)
    public static let paperRadius: CGFloat = 1.5
    public static let paperFold: CGFloat = 3
    /// A message arc bows this far right of its moment.
    public static let arcBow: CGFloat = 14
    public static let arcWidth: CGFloat = 1.2
    public static let arcDash: [CGFloat] = [3, 3]
    public static let lineWidth: CGFloat = 1.2
    public static let playheadWidth: CGFloat = 1.5
    public static let pillHeight: CGFloat = 20
    public static let pillPaddingX: CGFloat = 8
    /// Axis labels keep at least this much room between them.
    public static let axisLabelGap: CGFloat = 120
    /// A drag moves the playhead after this many points. Less is a click.
    public static let dragDistance: CGFloat = 2
    /// The space between two lines of one label.
    public static let lineGap: CGFloat = 1

    // MARK: - Event list

    public static let listWidth: CGFloat = 340
    public static let listHeight: CGFloat = 382
    public static let listTop: CGFloat = 64
    public static let chipHeight: CGFloat = 24
    public static let chipPaddingX: CGFloat = 10
    public static let rowDot: CGFloat = 8
    public static let rowPadding: CGFloat = 8
    /// The list shows this many rows before the playhead.
    public static let rowLimit = 80

    // MARK: - Old sessions

    /// One old session: its name over its project, with Open transcript and Resume.
    public static let sessionRow: CGFloat = 48
    /// The title of the list and the notice under it.
    public static let sessionHeader: CGFloat = 28
    /// The ring of an old session, as the dashed outline of the graph.
    public static let ringWidth: CGFloat = 1.5

    // MARK: - Fills, as opacities of the primary text color or of a tone

    public static let chipFill = 0.06
    public static let selectedFill = 0.18
    public static let buttonFill = 0.14
    public static let trackFill = 0.07
    public static let highlightFill = 0.08
    public static let gridOpacity = 0.06
    public static let laneStripe = 0.025
    public static let workingOpacity = 0.85
    public static let idleOpacity = 0.25
    public static let sleepingOpacity = 0.55
    public static let needsYouFill = 0.14
    public static let usageLine = 0.75
    public static let usageArea = 0.1
    public static let stackOpacity = 0.7
    public static let arcOpacity = 0.6

    // MARK: - Pace

    /// The play speeds, slowest first: 1, 8 and 60 times.
    public static let speeds: [Double] = [1, 8, 60]
    /// Play moves the playhead once per tick.
    public static let playTick: Duration = .milliseconds(100)
    /// While live, the timeline reads its range again this long after a patch.
    public static let liveRefresh: Duration = .seconds(2)
    /// The camera fits the replayed graph this long after it changed, so the layout has placed the nodes.
    public static let fitDelay: Duration = .seconds(1)
    /// The replay inspector reads at most this many transcript pages back to reach its moment.
    public static let pagesBack = 40
}
