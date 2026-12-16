import Foundation

extension Charts {
    /// Chart 6. One instance per message between two sessions. States: travelling, delivered, refused, undelivered, steady.
    public static let message = Chart<Scope, Event>(id: "message", initial: "travelling", states: [:])
}
