import Foundation

extension Charts {
    /// Chart 8. One instance per provider. States: unknown, agentOwns, haloOwns.
    public static let notificationOwnership = Chart<EmptyContext, Event>(id: "notificationOwnership", initial: "unknown", states: [:])
}
