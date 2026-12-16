import Foundation
import HaloKit
import HaloSystem
import XCTest

/// A store in a fresh temporary folder, removed when the test ends.
class StoreTestCase: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "halo-store-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    var file: URL { folder.appending(path: "data/halo.db") }

    func openStore() throws -> SQLiteStore { try SQLiteStore(at: file) }
}

let day0 = Date(timeIntervalSince1970: 1_797_292_800)  // 2026-12-15 00:00 UTC

func minutes(_ count: Double) -> Date { day0.addingTimeInterval(count * 60) }

func event(_ id: String, at: Date, about subject: String = "claude-code/session/a", _ kind: EventKind = .unblocked) -> Event {
    Event(id: EventID(id), at: at, provider: ProviderID("claude-code"), subject: NodeID(subject), kind: kind)
}

func world(at moment: Date, named name: String = "w") -> World {
    var world = World(at: moment)
    world.settings["test.name"] = .text(name)
    return world
}

func session(_ id: String, since: Date) -> Node {
    var node = Node(
        id: NodeID(id), kind: .session, provider: ProviderID("claude-code"), project: ProjectID("/Users/dev/code/halo"),
        name: "halo-core", state: "live.idle", since: since
    )
    node.facts.model = "claude-opus-4-5"
    node.facts.tokens = TokenCount(input: 1_200, output: 300, cacheRead: 40, cacheWrite: 5)
    node.facts.cost = Decimal(string: "0.42")
    return node
}

func ids(_ events: [Event]) -> [String] { events.map(\.id.raw) }
