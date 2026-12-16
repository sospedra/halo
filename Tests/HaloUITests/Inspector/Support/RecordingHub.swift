#if DEBUG
import Foundation
import HaloKit
import HaloUI
import XCTest

/// A hub with a fixed World that records every intent, serves transcript pages newest first, and serves events.
final class RecordingHub: Hub, @unchecked Sendable {
    let fixed: World
    private let lock = NSLock()
    private var recorded: [Intent] = []
    private var pages: [NodeID: [TranscriptItem]] = [:]
    private var stored: [Event] = []
    private var stream: AsyncStream<WorldPatch>.Continuation?
    var answer = IntentResult.accepted

    init(_ world: World) {
        fixed = world
    }

    static func busy() throws -> RecordingHub {
        RecordingHub(try PreviewHub.fixture("busy").fixed)
    }

    var intents: [Intent] { lock.withLock { recorded } }

    /// Rows of a transcript in time order. The hub serves them newest first, as the provider does (C4).
    func transcript(_ node: NodeID, rows: [TranscriptItem]) {
        lock.withLock { pages[node] = rows.reversed() }
    }

    func store(_ events: [Event]) {
        lock.withLock { stored = events }
    }

    func world() async -> World { fixed }

    func patches() -> AsyncStream<WorldPatch> {
        AsyncStream { continuation in lock.withLock { stream = continuation } }
    }

    func send(_ intent: Intent, from surface: SurfaceID) async -> IntentResult {
        lock.withLock { recorded.append(intent) }
        return answer
    }

    func transcript(_ node: NodeID, _ page: Page) async throws -> [TranscriptItem] {
        let newestFirst = lock.withLock { pages[node] ?? [] }
        guard let before = page.before else { return Array(newestFirst.prefix(page.limit)) }
        return Array(newestFirst.drop { $0.id != before }.dropFirst().prefix(page.limit))
    }

    func world(at moment: Date) async throws -> World { fixed }

    func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] {
        lock.withLock { stored.filter { range.contains($0.at) && (node == nil || $0.subject == node) } }
    }

    func health() async -> [ProviderID: [Check]] { [:] }
}

extension World {
    /// The id of the node with this name. Fails the test when there is none.
    func id(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> NodeID {
        try XCTUnwrap(nodes.values.first { $0.name == name }?.id, "no node named \(name)", file: file, line: line)
    }
}

/// A transcript row at a minute of the busy World's day.
func row(_ id: String, _ role: TranscriptItem.Role, _ text: String, minute: Int) -> TranscriptItem {
    TranscriptItem(id: id, at: Date(timeIntervalSince1970: 1_797_292_800 + Double(minute) * 60), role: role, text: text)
}
#endif
