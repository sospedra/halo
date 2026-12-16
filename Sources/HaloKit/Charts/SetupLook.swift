import Foundation

/// What a setup step looks like now, one case per state of chart 13.
/// The runtime applies a step in applying. The onboarding and Settings draw its switch from it.
public enum SetupLook: Sendable, Hashable, CaseIterable {
    case missing, applying, applied, declined, failed
}

extension ChartLooks {
    static let setups: [StatePath: SetupLook] = [
        // Chart 13. Setup step
        "missing": .missing, "applying": .applying, "applied": .applied, "declined": .declined, "failed": .failed,
    ]

    /// The look of a state of chart 13, from `World.setup` or `WorldPatch.setup`.
    /// Nil while the chart has not started the step.
    public func look(ofSetup state: StatePath?) -> SetupLook? {
        state.flatMap { Self.setups[$0] }
    }
}
