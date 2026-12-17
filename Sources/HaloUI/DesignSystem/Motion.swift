import Foundation
import SwiftUI

/// The shape of a timed change, from 0 to 1 over its duration.
public enum Curve: Sendable, Hashable {
    case linear
    case easeInOut
    /// A spring that settles at the end of its duration, with a small overshoot.
    case spring

    /// The progress at `t` in 0...1.
    public func value(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        switch self {
        case .linear: return t
        case .easeInOut: return t * t * (3 - 2 * t)
        case .spring: return Curve.springValue(t)
        }
    }

    /// A damped oscillator with damping ratio 0.8, scaled so it settles within 1% at t = 1.
    private static func springValue(_ t: Double) -> Double {
        guard t < 1 else { return 1 }
        let zeta = 0.8
        let omega = 6.0 / zeta
        let damped = omega * (1 - zeta * zeta).squareRoot()
        let decay = exp(-zeta * omega * t)
        return 1 - decay * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
    }
}

/// A duration and a curve.
public struct Timing: Sendable, Hashable {
    public var seconds: Double
    public var curve: Curve

    public init(_ seconds: Double, _ curve: Curve) {
        self.seconds = seconds
        self.curve = curve
    }
}

/// Every duration and motion of the Motion table. The second value of a pair applies with Reduce Motion.
public enum Motion {
    public static let nodeAppears = Timing(0.35, .spring)
    public static let nodeAppearsReduced = Timing(0.15, .linear)
    /// A node appears from this scale.
    public static let appearScale = 0.6
    public static let stateDot = Timing(0.2, .linear)
    /// The working spectrum turns once in this time.
    public static let spectrumTurn = 4.0
    /// The needs-you glow breathes between these opacities in this time.
    public static let breathPeriod = 2.4
    public static let breathRange: ClosedRange<Double> = 0.24...0.40
    /// Owned things orbit a working owner at this speed, in radians per second.
    public static let orbitSpeed = 0.15
    public static let swell = Timing(0.6, .easeInOut)
    public static let deliveredGlow = Timing(0.3, .easeInOut)
    public static let sizeChange = Timing(0.4, .spring)
    public static let compacting = Timing(0.6, .easeInOut)
    public static let camera = Timing(0.35, .easeInOut)
    /// A scroll or a pinch counts as over when the camera has not moved for this long. The graph then draws sharp.
    public static let cameraRest = 0.15
    /// Each frame spends this long at most on textures that draw again sharp, so the frame keeps its budget.
    public static let sharpenBudget = 0.002
    /// After a zoom past a caption mark every node draws again, for this long per frame at most.
    public static let passBudget = 0.002
    /// A hover shows the tooltip after this delay.
    public static let hoverDelay = 0.4
    /// Reduce Motion replaces every spring with this fade.
    public static let fadeReduced = Timing(0.15, .linear)

    /// The inspector spring: stiffness 300, damping 30.
    public static let inspector = Animation.interpolatingSpring(stiffness: 300, damping: 30)
    public static let inspectorReduced = Animation.linear(duration: fadeReduced.seconds)
}

/// How the inspector comes and goes: it slides in from the trailing edge, and fades under Reduce Motion (A5).
public enum PanelEntrance: Sendable, Equatable {
    case slide, fade

    public static func current(reduceMotion: Bool) -> PanelEntrance { reduceMotion ? .fade : .slide }

    public var transition: AnyTransition {
        switch self {
        case .slide: .move(edge: .trailing)
        case .fade: .opacity
        }
    }

    public var animation: Animation {
        switch self {
        case .slide: Motion.inspector
        case .fade: Motion.inspectorReduced
        }
    }
}
