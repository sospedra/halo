import Foundation

extension Charts {
    /// Chart 2. One instance per held permission request. States: pending, answered, passed, answeredElsewhere, expired, dropped.
    public static let permission = Chart<EmptyContext, Event>(id: "permission", initial: "pending", states: [:])
}
