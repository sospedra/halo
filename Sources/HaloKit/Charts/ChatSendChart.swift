import Foundation

extension Charts {
    /// Chart 11. One instance per message from the composer. States: sending, delivered, held, refused.
    public static let chatSend = Chart<EmptyContext, Event>(id: "chatSend", initial: "sending", states: [:])
}
