import Foundation

extension Charts {
    /// Chart 10. One instance for the app. States: booting.loading, booting.catchingUp, live, draining, stopped.
    public static let core = Chart<Scope, Event>(id: "core", initial: "booting.loading", states: [:])
}

/// The guards and actions of chart 10.
enum Core {
    static func isDraining(_ world: World) -> Bool { world.core == "draining" }
}
