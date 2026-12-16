import HaloKit

/// The agent providers of one app run. HaloApp is the only place that names them.
public struct ProviderRegistry: Sendable {
    /// In the order they were registered.
    public let all: [any AgentProvider]
    private let byID: [ProviderID: any AgentProvider]

    public init(_ providers: [any AgentProvider]) {
        all = providers
        byID = Dictionary(providers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public subscript(id: ProviderID) -> (any AgentProvider)? { byID[id] }

    /// The session that started the process, as the first provider that knows it says.
    public func owner(of sighting: ProcessSighting) -> NodeID? {
        all.lazy.compactMap { $0.owner(of: sighting) }.first
    }
}
