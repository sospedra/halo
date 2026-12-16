import Foundation
import HaloKit
import HaloSystem
import SQLite3
import XCTest

final class SQLiteStoreTests: StoreTestCase {
    func test_appendIsIdempotentOnEventID() async throws {
        let store = try openStore()
        let first = event("e1", at: minutes(1))
        try await store.append([first, event("e2", at: minutes(2))])
        try await store.append([first, event("e3", at: minutes(3))])

        let stored = try await store.events(after: nil, limit: 100)
        XCTAssertEqual(ids(stored), ["e1", "e2", "e3"])
        XCTAssertEqual(stored.first, first)
    }

    func test_eventsAfterAnIDPageInArrivalOrder() async throws {
        let store = try openStore()
        try await store.append([event("late", at: minutes(9)), event("early", at: minutes(1)), event("mid", at: minutes(5))])

        let page = try await store.events(after: EventID("late"), limit: 1)
        XCTAssertEqual(ids(page), ["early"])
        let rest = try await store.events(after: EventID("early"), limit: 10)
        XCTAssertEqual(ids(rest), ["mid"])
    }

    func test_eventsAfterAnUnknownIDFail() async throws {
        let store = try openStore()
        do {
            _ = try await store.events(after: EventID("gone"), limit: 10)
            XCTFail("expected a failure")
        } catch let failure as SQLiteStore.Failure {
            XCTAssertEqual(failure, .unknownEvent(EventID("gone")))
        }
    }

    func test_eventsInARangeFilterByTimeAndSubjectInTimeOrder() async throws {
        let store = try openStore()
        try await store.append([
            event("b2", at: minutes(20), about: "s/b"),
            event("a1", at: minutes(10), about: "s/a"),
            event("a3", at: minutes(30), about: "s/a"),
            event("a0", at: minutes(0), about: "s/a"),
        ])
        let range = DateInterval(start: minutes(10), end: minutes(30))

        let all = try await store.events(in: range, about: nil)
        XCTAssertEqual(ids(all), ["a1", "b2", "a3"])
        let aboutA = try await store.events(in: range, about: NodeID("s/a"))
        XCTAssertEqual(ids(aboutA), ["a1", "a3"])
    }

    func test_snapshotBeforeAMomentIsTheNewestAtOrBeforeIt() async throws {
        let store = try openStore()
        try await store.saveSnapshot(world(at: minutes(5), named: "five"))
        try await store.saveSnapshot(world(at: minutes(10), named: "ten"))

        let atTen = try await store.snapshot(before: minutes(10))
        XCTAssertEqual(atTen, world(at: minutes(10), named: "ten"))
        let beforeTen = try await store.snapshot(before: minutes(9))
        XCTAssertEqual(beforeTen, world(at: minutes(5), named: "five"))
        let beforeAll = try await store.snapshot(before: minutes(1))
        XCTAssertNil(beforeAll)
    }

    func test_R12_restorePointHoldsEveryEventStoredAfterTheNewestSnapshot() async throws {
        let store = try openStore()
        try await store.append([event("e1", at: minutes(1)), event("e2", at: minutes(2))])
        try await store.saveSnapshot(world(at: minutes(2), named: "after e2"))
        try await store.append([event("e3", at: minutes(3)), event("backfill", at: minutes(1.5)), event("e4", at: minutes(4))])

        let point = try await store.restorePoint()
        XCTAssertEqual(point.world, world(at: minutes(2), named: "after e2"))
        XCTAssertEqual(ids(point.events), ["e3", "backfill", "e4"])
    }

    func test_R12_restorePointWithNoSnapshotHoldsTheWholeLog() async throws {
        let store = try openStore()
        try await store.append([event("e1", at: minutes(1)), event("e2", at: minutes(2))])

        let point = try await store.restorePoint()
        XCTAssertNil(point.world)
        XCTAssertEqual(ids(point.events), ["e1", "e2"])
    }

    /// Schema v2 keeps each subject once and stores a shorter payload. A log that v1 wrote still reads after the
    /// upgrade, by time, by subject and by id, and new events follow the old ones.
    func test_R12_eventsStoredBeforeTheUpgradeStillRead() async throws {
        let call = ToolCall(id: ToolCallID("call-1"), tool: "Bash", verb: .run, summary: "swift build")
        let old = [event("v1-a", at: minutes(1).addingTimeInterval(0.123)), event("v1-b", at: minutes(2), about: "claude-code/session/b", .toolStarted(call))]
        try VersionOneLog.write(old, to: file)
        let store = try openStore()
        let new = event("v2-c", at: minutes(3), about: "claude-code/session/b", .toolEnded(call.id, .ok("done")))
        try await store.append([new])

        let restored = try await store.restorePoint()
        XCTAssertEqual(restored.events, old + [new])
        let range = DateInterval(start: minutes(0), end: minutes(5))
        let aboutB = try await store.events(in: range, about: NodeID("claude-code/session/b"))
        XCTAssertEqual(aboutB, [old[1], new])
        let contained = try await store.contains(EventID("v1-a"))
        XCTAssertTrue(contained)
    }

    func test_R9_seekPointStartsAtTheSnapshotBeforeTheMomentAndStopsAtTheMoment() async throws {
        let store = try openStore()
        try await store.append([event("e1", at: minutes(1))])
        try await store.saveSnapshot(world(at: minutes(1), named: "one"))
        try await store.append([event("e2", at: minutes(2)), event("e3", at: minutes(3))])
        try await store.saveSnapshot(world(at: minutes(3), named: "three"))
        try await store.append([event("e4", at: minutes(4))])

        let point = try await store.seekPoint(before: minutes(2.5))
        XCTAssertEqual(point.world, world(at: minutes(1), named: "one"))
        XCTAssertEqual(ids(point.events), ["e2"])
        let early = try await store.seekPoint(before: minutes(0.5))
        XCTAssertNil(early.world)
        XCTAssertEqual(ids(early.events), [])
    }

    func test_containsTellsAStoredID() async throws {
        let store = try openStore()
        try await store.append([event("e1", at: minutes(1))])

        let stored = try await store.contains(EventID("e1"))
        let absent = try await store.contains(EventID("e2"))
        XCTAssertTrue(stored)
        XCTAssertFalse(absent)
    }

    func test_reopenedStoreKeepsItsEventsAndSnapshots() async throws {
        try await openStore().append([event("e1", at: minutes(1))])
        try await openStore().saveSnapshot(world(at: minutes(1)))

        let reopened = try openStore()
        let point = try await reopened.restorePoint()
        XCTAssertEqual(point.world, world(at: minutes(1)))
        XCTAssertEqual(ids(point.events), [])
        let all = try await reopened.events(after: nil, limit: 10)
        XCTAssertEqual(ids(all), ["e1"])
    }

    func test_databaseFilesAreReadableByTheUserOnly() async throws {
        let store = try openStore()
        try await store.append([event("e1", at: minutes(1))])

        XCTAssertEqual(try mode(of: file.deletingLastPathComponent()), 0o700)
        for path in [file.path, file.path + "-wal", file.path + "-shm"] {
            XCTAssertEqual(try mode(of: URL(filePath: path)), 0o600, path)
        }
    }

    func test_openingTightensTheModesOfAnExistingFolderAndFile() throws {
        let data = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o644])

        _ = try openStore()
        XCTAssertEqual(try mode(of: data), 0o700)
        XCTAssertEqual(try mode(of: file), 0o600)
    }

    private func mode(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }
}

/// A store file as schema v1 wrote it: the subject as text in each row, and the whole event as JSON in the payload.
enum VersionOneLog {
    static let schema = """
        CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
        INSERT INTO grdb_migrations VALUES ('v1');
        CREATE TABLE events (
            seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE, at REAL NOT NULL,
            provider TEXT NOT NULL, subject TEXT NOT NULL, kind TEXT NOT NULL, payload BLOB NOT NULL
        );
        CREATE INDEX events_by_time ON events(at);
        CREATE INDEX events_by_subject ON events(subject, at);
        CREATE TABLE snapshots (seq INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, through INTEGER NOT NULL, world BLOB NOT NULL);
        CREATE INDEX snapshots_by_time ON snapshots(at);
        CREATE TABLE nodes (id TEXT PRIMARY KEY, kind TEXT NOT NULL, provider TEXT NOT NULL, owner TEXT, project TEXT NOT NULL, name TEXT NOT NULL, since REAL NOT NULL, node BLOB NOT NULL);
        CREATE TABLE edges (id TEXT PRIMARY KEY, source TEXT NOT NULL, target TEXT NOT NULL, kind TEXT NOT NULL, last_at REAL NOT NULL, edge BLOB NOT NULL);
        CREATE TABLE usage_hourly (
            hour INTEGER NOT NULL, node TEXT NOT NULL, model TEXT NOT NULL, input INTEGER NOT NULL, output INTEGER NOT NULL,
            cache_read INTEGER NOT NULL, cache_write INTEGER NOT NULL, cost TEXT, PRIMARY KEY (hour, node, model)
        ) WITHOUT ROWID;
        CREATE TABLE offsets (path TEXT PRIMARY KEY, inode INTEGER NOT NULL, position INTEGER NOT NULL);
        CREATE TABLE settings (key TEXT PRIMARY KEY, value BLOB NOT NULL);
        """

    static func write(_ events: [Event], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
        let encoder = HaloJSON.encoder()
        for event in events { try insert(event, encoder.encode(event), into: db) }
    }

    private static func insert(_ event: Event, _ payload: Data, into db: OpaquePointer?) throws {
        var statement: OpaquePointer?
        let sql = "INSERT INTO events (id, at, provider, subject, kind, payload) VALUES (?, ?, ?, ?, ?, ?)"
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, event.id.raw, -1, transient)
        sqlite3_bind_double(statement, 2, event.at.timeIntervalSince1970)
        sqlite3_bind_text(statement, 3, event.provider.raw, -1, transient)
        sqlite3_bind_text(statement, 4, event.subject.raw, -1, transient)
        sqlite3_bind_text(statement, 5, event.kind.name, -1, transient)
        _ = payload.withUnsafeBytes { sqlite3_bind_blob(statement, 6, $0.baseAddress, Int32($0.count), transient) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }
}
