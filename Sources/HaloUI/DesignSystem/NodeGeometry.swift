import Foundation

/// The measures of a session node. R is the ring radius in points. Every other measure derives from it.
public struct SessionGeometry: Sendable, Hashable {
    public let ringRadius: Double

    public init(ringRadius: Double) { self.ringRadius = ringRadius }

    /// R = 12 + 18 × √(tokens / 1,000,000), capped at 64. tokens is input plus output.
    public init(tokens: Int) {
        let grown = SessionGeometry.base + SessionGeometry.growth * (Double(max(tokens, 0)) / 1_000_000).squareRoot()
        self.init(ringRadius: min(grown, SessionGeometry.cap))
    }

    static let base = 12.0
    static let growth = 18.0
    static let cap = 64.0

    /// Ring width w = max(1.6, 0.05R).
    public var ringWidth: Double { max(1.6, 0.05 * ringRadius) }
    /// State dot radius s = max(2.8, 0.14R).
    public var dotRadius: Double { max(2.8, 0.14 * ringRadius) }
    /// Half-angle of the gap: (s + 2.2w) / R radians plus 3 degrees.
    public var gapHalfAngle: Double { (dotRadius + 2.2 * ringWidth) / ringRadius + 3 * .pi / 180 }
    /// The gap is centered here: 45 degrees, up and to the right.
    public static let gapCenter = Double.pi / 4
    /// Disc radius: R - w/2 - max(2.5, 0.1R).
    public var discRadius: Double { ringRadius - ringWidth / 2 - max(2.5, 0.1 * ringRadius) }
    /// Glow radius: 0.95R.
    public var glowRadius: Double { 0.95 * ringRadius }
    /// Glow blur: 7 pt under R 20, 12 pt under R 34, else 20 pt.
    public var glowBlur: Double {
        if ringRadius < 20 { return 7 }
        return ringRadius < 34 ? 12 : 20
    }
    /// Name size f = 0.34R, held between 11 and 14 pt.
    public var nameSize: Double {
        min(max(Double(TypeScale.nameRatio) * ringRadius, Double(TypeScale.nameRange.lowerBound)), Double(TypeScale.nameRange.upperBound))
    }
    /// The name curves under the ring on radius R + w/2 + f + 1.5.
    public var nameRadius: Double { ringRadius + ringWidth / 2 + nameSize + 1.5 }
    /// The second ring of a teammate: a hairline at R + 4.
    public var teammateRadius: Double { ringRadius + 4 }

    /// Activity bars: width max(1.3, 0.1r), gap 0.8 of the width, height up to 0.95r, for disc radius r.
    public var barWidth: Double { max(1.3, 0.1 * discRadius) }
    public var barGap: Double { 0.8 * barWidth }
    public var barHeight: Double { 0.95 * discRadius }
    public static let barCount = 7
    /// One bar covers this many seconds. Seven bars cover the last 70 s.
    public static let barSeconds = 10.0

    /// Ring fill opacity at p in 0...1 along the fill: 0.12 + 0.73p^1.6.
    public static func fillOpacity(_ p: Double) -> Double { 0.12 + 0.73 * pow(min(max(p, 0), 1), 1.6) }
}

/// What the state dot looks like in each state, as a multiple of s.
public enum DotStyle: Sendable, Hashable {
    case working, needsYou, error, idle

    public var scale: Double {
        switch self {
        case .working: 1
        case .needsYou: 1.15
        case .error: 1.1
        case .idle: 0.8
        }
    }

    /// The soft copy behind the working dot, as a multiple of s.
    public static let workingHalo = 1.7

    /// The glow opacity of a node in this state.
    public var glowOpacity: Double {
        switch self {
        case .working: 0.6
        case .needsYou: 0.32
        case .error: 0.3
        case .idle: 0.16
        }
    }
}

/// Opacities and sizes of the other session states and the other shapes.
public enum ShapeMetrics {
    /// An idle node draws its ring, disc and bars at this opacity.
    public static let idleOpacity = 0.62
    /// A sleeping node draws its disc at this opacity.
    public static let sleepingDiscOpacity = 0.6
    /// The dots of a sleeping ring, spaced this far apart along the ring.
    public static let sleepingDotSpacing = 6.0
    /// Dormant: a dashed outline in the light tone at 45%, 1.5 pt, dash 2 and 4.
    public static let dormantOpacity = 0.45
    public static let dormantWidth = 1.5
    public static let dormantDash: [Double] = [2, 4]
    /// The glow of the light tone: mix(light, deep, 0.35).
    public static let glowMix = 0.35
    /// The disc gradient: mix(light, deep, 0.4), mix(light, deep, 0.78), mix(deep, black, 0.2).
    public static let discMixes = (top: 0.4, middle: 0.78, bottom: 0.2)
    public static let innerEdgeWidth = 0.8

    /// Subagent: r from 7 to 16, half the session formula. A 1 pt ring at r + 2.4.
    public static let subagentRange: ClosedRange<Double> = 7...16
    public static let subagentRingGap = 2.4
    public static let subagentRingWidth = 1.0
    /// Process: a squircle of 18 pt, corner 0.3 of its side. One that listens is 22 pt.
    public static let processSide = 18.0
    public static let listeningSide = 22.0
    public static let squircleCorner = 0.3
    /// Connection: a hexagon of 12 pt radius, edge 1 pt.
    public static let hexagonRadius = 12.0
    public static let hexagonEdge = 1.0
    /// Artifact: a paper card of 22 by 28 pt. Missing: 40% opacity.
    public static let paper = CGSize(width: 22, height: 28)
    public static let paperFold = 7.0
    public static let missingOpacity = 0.4
    /// A badge with an exclamation mark, on a failed process and a failed line.
    public static let badgeRadius = 6.0
    /// The green dot of an open port, at the top left of the squircle.
    public static let portDotRadius = 3.0
    /// The space between a shape and the text under it.
    public static let textGap = 4.0
    /// Gone things fade to this before they leave.
    public static let goneOpacity = 0.0
}

/// The four line drawings and the swell.
public enum LineMetrics {
    /// v = min(1, log2(1 + volume) / 6).
    public static func weight(volume: Int) -> Double { min(1, log2(1 + Double(max(volume, 0))) / 6) }
    /// Width is 0.7 + 2.4v pt.
    public static func width(volume: Int) -> Double { 0.7 + 2.4 * weight(volume: volume) }
    /// Opacity is 0.12 + 0.32v.
    public static func opacity(volume: Int) -> Double { 0.12 + 0.32 * weight(volume: volume) }

    /// A talks line bows by this share of its length.
    public static let talkBow = 0.12
    /// The swell adds up to this width, in a gaussian with sigma at this share of the length.
    public static let swellGain = 2.6
    public static let toolSwellGain = 1.4
    public static let swellSigma = 0.05
    /// A failed delivery draws thin, in state.error, dashed.
    public static let failedWidth = 1.0
    public static let failedOpacity = 0.9
    /// Dash patterns, as on and off lengths in points.
    public static let dotted: (on: Double, off: Double) = (1.2, 3)
    public static let dashed: (on: Double, off: Double) = (4, 4)
    /// The arrowhead of a becomes line.
    public static let arrowLength = 7.0
    /// The bitmap of a line is this tall, so the swell fits.
    public static let spriteHeight = 12.0
}

/// The forces of the layout.
public enum LayoutMetrics {
    /// Sessions repel each other with this many-body strength.
    public static let sessionCharge = -400.0
    /// Every node repels every other with this light many-body strength, so owned things spread around their owner.
    public static let ownedCharge = -30.0
    public static let ownedChargeShare = 0.1
    /// A collide force keeps sessions and their captions apart at R + 28.
    public static let sessionClearance = 28.0
    /// Link lengths: R + 44 for subagents, R + 30 for processes and other owned things.
    public static let subagentLink = 44.0
    public static let ownedLink = 30.0
    /// Two sessions that talk link at 220 pt, weakly.
    public static let talkLink = 220.0
    public static let talkStiffness = 0.05
    /// How strongly the sessions of one project pull toward their centroid.
    public static let projectPull = 0.04
    /// How hard a node inside a caption box is pushed out of it, per point of overlap and tick.
    public static let captionPush = 0.3
    /// A weak pull of the whole graph toward the origin. It pulls harder up and down, so the graph
    /// spreads like the window, wider than tall.
    public static let centerPull = 0.012
    public static let aspect = 1.8
    /// Projects start on a circle of this radius.
    public static let seedRadius = 260.0
    /// The simulation ticks this often, and sleeps under alpha 0.001.
    public static let ticksPerSecond = 120.0
    public static let alphaMin = 0.001
    public static let alphaDecay = 0.0228
    /// A small change reheats the simulation to this alpha.
    public static let reheat = 0.3
}

/// The small measures inside the shapes: decoration the spec leaves to the drawing. Ratios are of the shape's size.
public enum ShapeDetail {
    /// Room around a small shape's bitmap for arcs, badges and the fresh glow.
    public static let margin = 8.0
    /// A squircle that listens is this much wider than its port text.
    public static let portPadding = 8.0
    public static let subagentFillOpacity = 0.7
    /// The top of a squircle's gradient: mix(light, deep, 0.35).
    public static let squircleTopMix = 0.35
    /// Two broadcast arcs at the top right of a squircle that listens.
    public static let broadcastRadii = [5.0, 8.5]
    public static let broadcastInset = 3.0
    public static let broadcastSpan = (from: 0.05 * Double.pi, to: 0.45 * Double.pi)
    public static let broadcastWidth = 1.0
    /// The light edge glow of a fresh artifact.
    public static let freshBlur = 6.0
    public static let freshOpacity = 0.8
    /// The printed lines of the paper card: inset, top, spacing, thickness and the widths of full and last lines.
    public static let paperLines = (inset: 4.0, top: 12.0, spacing: 4.0, thickness: 1.2, full: 0.6, last: 0.4, count: 4)
    /// The clock face of a sleeping session: hand lengths and width, as shares of the disc radius.
    public static let clock = (minute: 0.55, hour: 0.38, width: 0.09, minimumWidth: 1.2)
    /// The dots of a sleeping ring: the head dot and the others, as multiples of the ring width.
    public static let sleepingDots = (head: 1.1, other: 0.6, opacity: 0.85)
    /// The soft copy behind the working dot draws at this opacity.
    public static let softDotOpacity = 0.85
    /// The glow of a working subagent reaches this many times its radius.
    public static let subagentGlow = 1.2
    /// The three bars inside a process: width share, height shares, step in widths, wave and speed in radians per second.
    public static let processBars = (width: 0.1, heights: [0.45, 0.8, 0.6], step: 1.8, wave: 0.25, speed: 6.0)
    /// A pull request symbol draws at this share of its text size.
    public static let symbolScale = 0.85
    /// The note of a becomes line sits this far above it.
    public static let noteLift = 2.0
    /// A double click frames the node and what it owns with this margin.
    public static let zoomMargin = 60.0
    /// Reduce Motion brightens a line by this much in place of the swell.
    public static let reducedBrighten = 0.4
    /// One step of a mouse wheel zooms by this share.
    public static let wheelZoom = 0.05
    /// The collide margin of a small shape around its hit area.
    public static let ownedClearance = 8.0
}
