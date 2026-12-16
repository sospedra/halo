import Foundation

extension Charts {
    /// Chart 4. One instance per tool server and project. States: ready, calling, failing, gone.
    public static let connection = Chart<EmptyContext, Event>(id: "connection", initial: "calling", states: [:])
}
