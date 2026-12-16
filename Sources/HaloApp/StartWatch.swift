import Foundation
import HaloKit

/// A provider that also reports its answer to each start command. No chart takes that answer, so the
/// new session sheet hears it here, and shows a refused or unsupported start. Everything else passes through.
struct StartWatch: AgentProvider {
    let base: any AgentProvider
    let heard: @Sendable (CommandResult) -> Void

    var id: ProviderID { base.id }
    var displayName: String { base.displayName }
    var capabilities: Capabilities { base.capabilities }

    func events() -> AsyncStream<Event> { base.events() }

    func perform(_ command: Command) async -> CommandResult {
        let result = await base.perform(command)
        if case .start = command { heard(result) }
        return result
    }

    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        try await base.transcript(node, page)
    }

    func owner(of process: ProcessSighting) -> NodeID? { base.owner(of: process) }
    func setupSteps() async -> [SetupStep] { await base.setupSteps() }
    func apply(_ step: SetupStep) async throws { try await base.apply(step) }
    func health() async -> [Check] { await base.health() }
}
