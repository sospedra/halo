import Foundation

extension Charts {
    /// Chart 5. One instance per written file. States: fresh, settled, missing, gone.
    public static let artifact = Chart<Scope, Event>(id: "artifact", initial: "fresh", states: [:])
}
