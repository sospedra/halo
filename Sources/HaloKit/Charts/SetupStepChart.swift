import Foundation

extension Charts {
    /// Chart 13. One instance per setup step of a provider. States: missing, applying, applied, declined, failed.
    public static let setupStep = Chart<EmptyContext, Event>(id: "setupStep", initial: "missing", states: [:])
}
