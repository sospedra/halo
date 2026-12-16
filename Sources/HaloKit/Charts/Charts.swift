import Foundation

/// The statecharts of the domain. Each one is a data table that `step` runs.
/// The UI chart holds view state only, so it lives in HaloUI.
public enum Charts {}

/// The context of a chart whose table is still empty. Each chart replaces it with its own context.
public struct EmptyContext: ChartInstance, Sendable, Equatable {
    public var instance: String
    public init(instance: String) { self.instance = instance }
}
