import Foundation

extension Charts {
    /// Chart 10. One instance for the app. States: booting.loading, booting.catchingUp, live, draining, stopped.
    public static let core = Chart<EmptyContext, Event>(id: "core", initial: "booting.loading", states: [:])
}
