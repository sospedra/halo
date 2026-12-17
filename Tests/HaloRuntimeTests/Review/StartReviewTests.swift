import Foundation
import HaloKit
import HaloRuntime
import HaloSystem
import SQLite3
import XCTest

/// Review finding 05: rows that do not decode must not stop the start.
final class StartReviewTests: RuntimeTestCase {
    /// After a downgrade or a bad write, one event and the newest snapshot do not decode. The start skips both,
    /// keeps the bad rows in the store, and restores from the newest snapshot that decodes, so Halo still starts.
    func test_review05_startSkipsRowsThatDoNotDecode() async throws {
        let store = try SQLiteStore(at: file)
        try await store.append([event("e1", at: minutes(1))])
        try await store.saveSnapshot(trail(["e1"], at: minutes(1)))
        try await store.append([event("e2", at: minutes(2)), event("bad", at: minutes(3)), event("e4", at: minutes(4))])
        try await store.saveSnapshot(trail(["e1", "e2", "bad", "e4"], at: minutes(4)))
        try execute(#"UPDATE events SET payload = CAST('{"id":1}' AS BLOB) WHERE id = 'bad'"#)
        try execute("UPDATE snapshots SET world = x'00' WHERE seq = (SELECT MAX(seq) FROM snapshots)")

        let runtime = try await started(parts(store))
        let restored = Tally.ids(of: await runtime.world)
        XCTAssertEqual(Array(restored.prefix(3)), ["e1", "e2", "e4"])
        let kept = try await store.contains(EventID("bad"))
        XCTAssertTrue(kept, "the bad row stays for diagnostics")
        await runtime.stop()
    }

    func trail(_ ids: [String], at moment: Date) -> World {
        var world = World(at: moment)
        world.settings[Tally.key] = .text(ids.joined(separator: ","))
        return world
    }

    /// Changes the database behind the store's back, as a bad write or an older Halo would.
    func execute(_ sql: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(file.path, &db) == SQLITE_OK, sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
