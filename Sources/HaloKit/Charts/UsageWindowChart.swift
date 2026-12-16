import Foundation

extension Charts {
    /// Chart 7. One instance per plan window. States: unknown, ok, ahead, warn80, warn95, limited.
    public static let usageWindow = Chart<EmptyContext, Event>(id: "usageWindow", initial: "unknown", states: [:])
}
