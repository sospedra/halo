import Foundation

extension Charts {
    /// Chart 3. One instance per process. States: running, listening, exited.ok, exited.failed, gone.
    public static let process = Chart<EmptyContext, Event>(id: "process", initial: "running", states: [:])
}
