import Foundation
import HaloKit
import HaloSystem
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
