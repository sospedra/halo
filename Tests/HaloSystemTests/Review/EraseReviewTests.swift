import Foundation
import HaloKit
import HaloSystem
import XCTest

/// Review finding 22: Privacy › Erase history removes the past from the files, not only from the tables.
final class EraseReviewTests: StoreTestCase {
    let marker = "zebra-summary-7f3a"

    func test_review22_erasedHistoryLeavesNoTraceInTheFiles() async throws {
        let store = try openStore()
        let subject = "claude-code/session/\(marker)"
        try await store.append((0..<200).map { event("e\($0)", at: minutes(Double($0)), about: subject) })
        var kept = world(at: minutes(300))
        kept.nodes[NodeID(subject)] = session(subject, since: minutes(0))
        try await store.saveSnapshot(kept)
        XCTAssertTrue(onDisk(marker), "the history is on disk before the erase")

        try await store.eraseHistory()
        XCTAssertFalse(onDisk(marker))
    }

    /// True when the database file or its WAL holds the text.
    func onDisk(_ text: String) -> Bool {
        [file.path, file.path + "-wal"].contains { path in
            FileManager.default.contents(atPath: path)?.range(of: Data(text.utf8)) != nil
        }
    }
}
