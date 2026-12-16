import Foundation

extension Charts {
    /// Chart 9. One instance per provider. States: absent, hookless, hooked.
    public static let providerLink = Chart<Scope, Event>(id: "providerLink", initial: "absent", states: [:])
}

/// The link states of chart 9.
enum Link {
    static let hooked: StatePath = "hooked"
}
