import Foundation

extension Charts {
    /// Chart 9. One instance per provider. States: absent, hookless, hooked.
    public static let providerLink = Chart<EmptyContext, Event>(id: "providerLink", initial: "absent", states: [:])
}
