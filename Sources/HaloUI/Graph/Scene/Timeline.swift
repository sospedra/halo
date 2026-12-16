import Foundation
import SpriteKit

/// Opens and closes the frame loop. The view pauses while the gate is closed, so a still graph draws no frames.
@MainActor public final class FrameGate {
    public private(set) var isOpen = true
    /// The view that hosts the scene follows the gate through this.
    public var onChange: ((Bool) -> Void)?

    public init() {}

    func set(open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        onChange?(open)
    }
}

/// One timed change: a timing, what each frame applies, and what runs at the end.
struct Tween {
    let timing: Timing
    let apply: (Double) -> Void
    var done: (() -> Void)?
    var start: TimeInterval?

    init(_ timing: Timing, apply: @escaping (Double) -> Void) {
        self.timing = timing
        self.apply = apply
    }

    /// The same change, with an action at its end.
    func then(_ action: @escaping () -> Void) -> Tween {
        var next = self
        next.done = action
        return next
    }
}

/// Timed changes of the scene: appear, leave, swell, glow, size, camera. Each runs from its first frame.
@MainActor final class Timeline {
    private var tweens: [AnyHashable: Tween] = [:]
    private(set) var now: TimeInterval = 0

    var isActive: Bool { !tweens.isEmpty }

    /// Runs the tween's `apply` with the curve's progress on every frame for its duration. A tween with the same key is replaced.
    func run(_ key: AnyHashable, _ tween: Tween) {
        tweens[key] = tween
        tween.apply(0)
    }

    func isRunning(_ key: AnyHashable) -> Bool { tweens[key] != nil }

    func cancel(_ key: AnyHashable) { tweens[key] = nil }

    /// Advances every tween to `time`.
    func step(to time: TimeInterval) {
        now = time
        var finished: [AnyHashable] = []
        for (key, tween) in tweens {
            var start = tween.start ?? time
            if tween.start == nil || time < start {
                start = time
                tweens[key]?.start = time
            }
            let progress = tween.timing.seconds > 0 ? (time - start) / tween.timing.seconds : 1
            tween.apply(tween.timing.curve.value(min(progress, 1)))
            if progress >= 1 { finished.append(key) }
        }
        for key in finished {
            let done = tweens[key]?.done
            tweens[key] = nil
            done?()
        }
    }
}
