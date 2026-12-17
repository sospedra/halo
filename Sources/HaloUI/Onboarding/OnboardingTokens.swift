import Foundation
import HaloKit

// The sizes, durations and tones of the onboarding sheet (§ Screens › Onboarding), measured on the Onboarding
// boards at 1440 by 900. They extend the design system's own namespaces, so the views read them as design tokens.

extension Metrics {
    public enum Onboarding {
        /// The sheet is 760 pt wide. Steps 1 to 6 share one height, so the footer never jumps.
        public static let width: CGFloat = 760
        public static let bodyHeight: CGFloat = 474
        public static let padding: CGFloat = 36
        /// The lines of the Welcome step wrap at this width.
        public static let welcomeWidth: CGFloat = 560
        public static let footerHeight: CGFloat = 66
        /// Between the title and its line, and between the blocks of a step.
        public static let titleGap: CGFloat = 8
        /// Between the lines of one row.
        public static let lineGap: CGFloat = 2
        public static let blockGap: CGFloat = 20
        /// A row of a grouped list: its inside space, its icon tile and the gap after the tile.
        public static let rowPadding: CGFloat = 12
        public static let rowGap: CGFloat = 12
        public static let tile: CGFloat = 34
        public static let tileSymbol: CGFloat = 15
        /// The exact change of a setup step shows in a box this tall at most.
        public static let changeHeight: CGFloat = 92
        /// The seven step marks: a dot, and a wider mark for the current step.
        public static let markDot: CGFloat = 4
        public static let markCurrent: CGFloat = 18
        public static let markGap: CGFloat = 7
        /// The progress ring of the work behind the sheet.
        public static let ring: CGFloat = 14
        public static let ringWidth: CGFloat = 2
        /// How much of the ring the turning arc covers.
        public static let ringArc = 0.7
        public static let buttonHeight: CGFloat = 32
        /// The switches of the sheet.
        public static let switchSize = CGSize(width: 38, height: 22)
        public static let knobInset: CGFloat = 2
        public static let disabledOpacity = 0.45
        public static let buttonPaddingX: CGFloat = 16
        /// The space beside the title of one segment of a choice.
        public static let segmentPadding: CGFloat = 10
        public static let buttonGap: CGFloat = 8
        /// The Halo mark of the Welcome step, as a session of this ring radius.
        public static let markRadius = 44.0
        /// The mark takes this much height. Its glow spills past it, as on the Welcome board.
        public static let markFrame: CGFloat = 112
        /// A glow fades out this many blur widths past its disc. A lesson picture leaves that much room.
        public static let glowSigmas = 3.0
        /// The session of the first lesson, and the canvas it draws on.
        public static let lessonRadius = 56.0
        public static let lessonCanvas = CGSize(width: 260, height: 250)
        /// With Motion on Lively, the session of the first lesson drifts this far from its place.
        public static let drift: CGFloat = 4
        /// The old session beside its choice, and the specimen of a thing the graph hides.
        public static let oldSessionCanvas = CGSize(width: 32, height: 32)
        public static let hiddenOpacity = 0.3
        public static let legendIcon: CGFloat = 28
        public static let legendSymbol: CGFloat = 19
        public static let legendDot: CGFloat = 10
        public static let dotGap: CGFloat = 6
        /// The five shape cards and the canvas of a shape.
        public static let shapeCard = CGSize(width: 129, height: 153)
        public static let shapeGap: CGFloat = 10
        public static let shapeCanvas = CGSize(width: 64, height: 52)
        /// A line drawing between its two end dots. A talks line bows up by 12% of its length,
        /// so the line sits low in its picture.
        public static let lineCanvas = CGSize(width: 156, height: 40)
        public static let lineBase = 10.0
        public static let lineEnd = 3.5
        public static let lineVolume = 40
        /// One key of the Keys step.
        public static let keyRow: CGFloat = 37
        /// The count tiles of the Ready step.
        public static let countHeight: CGFloat = 88
        /// The sessions of the lesson specimens: tokens and context.
        public static let lessonTokens = 6_100_000
        public static let markTokens = 3_200_000
        public static let lessonContext = 0.62
    }
}

extension Motion {
    public enum Onboarding {
        /// The arc of the progress ring turns once in this time.
        public static let ringTurn = 1.2
        /// With Motion on Lively, the session of the first lesson drifts once around in this time.
        public static let driftTurn = 6.0
    }
}

extension Tokens {
    public enum Onboarding {
        /// The fill and the separators of a grouped list.
        public static let group = Tone.white(0.04)
        public static let separator = hairline
        /// The box that shows the exact change of a setup step.
        public static let code = Tone.black.opacity(0.28)
        /// A secondary button, and the selected segment of a choice.
        public static let control = Tone.white(0.1)
        public static let selected = Tone.white(0.16)
        public static let unselected = Tone.white(0)
        /// The tiles behind the row symbols.
        public static let hooks = Finish.lavender.tones.deep
        public static let statusLine = Finish.glacier.tones.deep
        public static let notifications = State.error
        public static let owner = State.needsYou
        public static let login = State.portOpen
        public static let menuBar = State.idle
        public static let terminal = accent
        /// The callout of sessions that stay read-only until they restart.
        public static let callout = State.needsYou.opacity(0.08)
        public static let calloutEdge = State.needsYou.opacity(0.35)
        /// The count of read-only sessions, and a step that failed.
        public static let readOnly = State.needsYou
        public static let failed = State.error
        /// The ring when the work is done, and an allowed permission.
        public static let done = State.portOpen
        /// The track of the progress ring.
        public static let ringTrack = Tone.white(0.12)
    }
}
