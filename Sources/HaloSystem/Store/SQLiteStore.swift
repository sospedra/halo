import Foundation
import GRDB
import HaloKit

/// The event log and its caches, in one SQLite file in WAL mode.
/// The file is mode 0600 inside a folder of mode 0700. `SQLiteStore` is the only type that opens it.
///
/// Each snapshot records the last event its World holds. A restart replays exactly the events stored
/// after that one, in the order they arrived, so a late backfill with an older time is never lost.
public final class SQLiteStore: Store, Sendable {
    public enum Failure: Error, Equatable {
        case unknownEvent(EventID)
    }

    /// Where the app keeps its database. Tests always pass a folder of their own.
    public static var defaultFile: URL {
        URL.applicationSupportDirectory.appending(path: "Halo/halo.db")
    }

    static let snapshotsKeptWhole: TimeInterval = 24 * 3600

    private let pool: DatabasePool
    private let file: URL

    public init(at file: URL) throws {
        try Files.prepare(folder: file.deletingLastPathComponent())
        try Files.prepare(database: file)
        self.file = file
        pool = try DatabasePool(path: file.path, configuration: Self.configuration)
        try Schema.migrator.migrate(pool)
        try Files.restrict(siblingsOf: file)
    }

    private static var configuration: Configuration {
        var configuration = Configuration()
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in try db.execute(sql: "PRAGMA synchronous = NORMAL") }
        return configuration
    }

    // MARK: - Store

    public func append(_ events: [Event]) async throws {
        guard !events.isEmpty else { return }
        let encoder = HaloJSON.encoder()
        let rows = try events.map { try EventRow($0, encoder) }
        try await pool.write { db in
            let providers = try Names.numbers(Set(rows.map(\.provider)), in: .providers, db)
            let subjects = try Names.numbers(Set(rows.map(\.subject)), in: .subjects, db)
            let insert = try db.cachedStatement(sql: "INSERT OR IGNORE INTO events (id, at, provider, subject, payload) VALUES (?, ?, ?, ?, ?)")
            for row in rows { try insert.execute(arguments: row.arguments(providers, subjects)) }
        }
    }

    public func events(after id: EventID?, limit: Int) async throws -> [Event] {
        let rows = try await pool.read { db in
            let start = try id.map { try Self.sequence(of: $0, db) } ?? 0
            return try StoredEvent.fetch(db, "WHERE e.seq > ? ORDER BY e.seq LIMIT ?", [start, limit])
        }
        return Codec.events(rows)
    }

    public func events(in range: DateInterval, about node: NodeID?) async throws -> [Event] {
        let bounds: StatementArguments = [range.start.stored, range.end.stored]
        let rows = try await pool.read { db in
            guard let node else {
                return try StoredEvent.fetch(db, "WHERE e.at >= ? AND e.at <= ? ORDER BY e.at, e.seq", bounds)
            }
            let clauses = "WHERE e.subject = (SELECT n FROM subjects WHERE raw = ?) AND e.at >= ? AND e.at <= ? ORDER BY e.at, e.seq"
            return try StoredEvent.fetch(db, clauses, [node.raw] + bounds)
        }
        return Codec.events(rows)
    }

    /// Saves the World as it stands after every event stored so far. The runtime flushes before it calls this.
    public func saveSnapshot(_ world: World) async throws {
        let packed = try Codec.pack(world)
        let projection = try Projection(world)
        try await pool.write { db in
            let through = try Int64.fetchOne(db, sql: "SELECT COALESCE(MAX(seq), 0) FROM events") ?? 0
            try db.execute(sql: "INSERT INTO snapshots (at, through, world) VALUES (?, ?, ?)", arguments: [world.at.stored, through, packed])
            try projection.write(db)
        }
    }

    /// The newest snapshot taken at or before the moment.
    public func snapshot(before moment: Date) async throws -> World? {
        let row = try await pool.read { db in
            try SnapshotRow.fetch(db, "SELECT at, through, world FROM snapshots WHERE at <= ? ORDER BY at DESC, seq DESC LIMIT 1", [moment.stored])
        }
        return try row.map { try Codec.unpack($0.world) }
    }

    /// Drops events and snapshots older than the cutoff. Snapshots more than 24 hours older than the newest
    /// keep one per hour. Projected nodes and edges idle since the cutoff go too, with the offsets of files
    /// that no longer exist. Hourly usage and settings stay.
    public func prune(olderThan cutoff: Date) async throws {
        try await pool.write { db in
            let edge: StatementArguments = [cutoff.stored]
            try db.execute(sql: "DELETE FROM events WHERE at < ?", arguments: edge)
            try db.execute(sql: "DELETE FROM snapshots WHERE at < ?", arguments: edge)
            try db.execute(sql: "DELETE FROM nodes WHERE since < ?", arguments: edge)
            try db.execute(sql: "DELETE FROM edges WHERE last_at < ?", arguments: edge)
            try Self.thinSnapshots(db)
        }
        try await removeOffsetsOfMissingFiles()
    }

    /// Privacy › Erase history: every event with its subject and provider names, snapshot, projected node
    /// and edge, and the hourly usage go.
    /// Settings stay, and so do the transcript offsets, so the provider reads no old line again.
    /// The files keep no trace: secure_delete zeroes the freed pages, VACUUM rebuilds the database,
    /// and a truncating checkpoint empties the WAL.
    public func eraseHistory() async throws {
        try await pool.write { db in
            try db.execute(sql: "PRAGMA secure_delete = ON")
            for table in ["events", "subjects", "providers", "snapshots", "nodes", "edges", "usage_hourly"] {
                try db.execute(sql: "DELETE FROM \(table)")
            }
        }
        try await pool.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA secure_delete = OFF")
            try db.execute(sql: "VACUUM")
            try db.checkpoint(.truncate)
        }
    }

    // MARK: - Restart and History

    /// True when the log holds an event with this id.
    public func contains(_ id: EventID) async throws -> Bool {
        try await pool.read { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM events WHERE id = ?)", arguments: [id.raw]) ?? false
        }
    }

    /// The newest snapshot that decodes, and every event stored after it, in the order they arrived.
    /// A snapshot that does not decode stays in the table for diagnostics, and an older one takes its place.
    public func restorePoint() async throws -> (world: World?, events: [Event]) {
        let (world, rows) = try await pool.read { db in
            let (world, through) = try Self.newestReadableSnapshot(db)
            return (world, try StoredEvent.fetch(db, "WHERE e.seq > ? ORDER BY e.seq", [through]))
        }
        return (world, Codec.events(rows))
    }

    /// The newest snapshot at or before the moment, and the events after it up to the moment, in the order
    /// they arrived. An event that arrived after the snapshot with a time before it is left out.
    public func seekPoint(before moment: Date) async throws -> (world: World?, events: [Event]) {
        let (row, rows) = try await pool.read { db in
            let row = try SnapshotRow.fetch(db, "SELECT at, through, world FROM snapshots WHERE at <= ? ORDER BY at DESC, seq DESC LIMIT 1", [moment.stored])
            let window: StatementArguments = [row?.at ?? -Double.greatestFiniteMagnitude, moment.stored, row?.through ?? 0]
            return (row, try StoredEvent.fetch(db, "WHERE e.at >= ? AND e.at <= ? AND e.seq > ? ORDER BY e.seq", window))
        }
        return (try row.map { try Codec.unpack($0.world) }, Codec.events(rows))
    }

    // MARK: - Projections

    /// Every node the snapshots have seen in the last 30 days, also dormant and ended ones.
    public func nodes() async throws -> [Node] {
        let blobs = try await pool.read { db in try Data.fetchAll(db, sql: "SELECT node FROM nodes ORDER BY id") }
        return try blobs.map { try Codec.decode(Node.self, $0) }
    }

    public func edges() async throws -> [Edge] {
        let blobs = try await pool.read { db in try Data.fetchAll(db, sql: "SELECT edge FROM edges ORDER BY id") }
        return try blobs.map { try Codec.decode(Edge.self, $0) }
    }

    /// The hourly running totals inside the range, oldest first.
    public func usage(in range: DateInterval) async throws -> [UsageHour] {
        let hours: StatementArguments = [Projection.hour(of: range.start), Projection.hour(of: range.end)]
        return try await pool.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM usage_hourly WHERE hour >= ? AND hour <= ? ORDER BY hour, node, model", arguments: hours)
                .map(UsageHour.init)
        }
    }

    public func settings() async throws -> [String: SettingValue] {
        let rows = try await pool.read { db in
            try Row.fetchAll(db, sql: "SELECT key, value FROM settings").map { ($0["key"] as String, $0["value"] as Data) }
        }
        return try Dictionary(uniqueKeysWithValues: rows.map { ($0.0, try Codec.decode(SettingValue.self, $0.1)) })
    }

    public func offset(of path: String) async throws -> FileOffset? {
        try await pool.read { db in
            try Row.fetchOne(db, sql: "SELECT path, inode, position FROM offsets WHERE path = ?", arguments: [path])
                .map { FileOffset(path: $0["path"], inode: $0["inode"], position: $0["position"]) }
        }
    }

    public func saveOffset(_ offset: FileOffset) async throws {
        try await pool.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO offsets (path, inode, position) VALUES (?, ?, ?)", arguments: [offset.path, offset.inode, offset.position])
        }
    }

    // MARK: - Helpers

    private static func sequence(of id: EventID, _ db: Database) throws -> Int64 {
        guard let seq = try Int64.fetchOne(db, sql: "SELECT seq FROM events WHERE id = ?", arguments: [id.raw]) else {
            throw Failure.unknownEvent(id)
        }
        return seq
    }

    private static func newestReadableSnapshot(_ db: Database) throws -> (World?, Int64) {
        let rows = try Row.fetchCursor(db, sql: "SELECT through, world FROM snapshots ORDER BY seq DESC")
        while let row = try rows.next() {
            if let world = try? Codec.unpack(row["world"]) { return (world, row["through"]) }
        }
        return (nil, 0)
    }

    private static func thinSnapshots(_ db: Database) throws {
        guard let newest = try Double.fetchOne(db, sql: "SELECT MAX(at) FROM snapshots") else { return }
        let limit: StatementArguments = [newest - snapshotsKeptWhole]
        try db.execute(sql: """
            DELETE FROM snapshots WHERE at < ? AND seq NOT IN (
                SELECT MAX(seq) FROM snapshots WHERE at < ? GROUP BY CAST(at / 3600 AS INTEGER)
            )
            """, arguments: limit + limit)
    }

    private func removeOffsetsOfMissingFiles() async throws {
        let paths = try await pool.read { db in try String.fetchAll(db, sql: "SELECT path FROM offsets") }
        let missing = paths.filter { !FileManager.default.fileExists(atPath: $0) }
        guard !missing.isEmpty else { return }
        try await pool.write { db in
            for path in missing { try db.execute(sql: "DELETE FROM offsets WHERE path = ?", arguments: [path]) }
        }
    }
}

/// The modes of the data folder and the database files.
enum Files {
    static func prepare(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

    /// An empty file is a valid database. Creating it first gives it mode 0600, and SQLite gives the WAL files the same mode.
    static func prepare(database file: URL) throws {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
    }

    static func restrict(siblingsOf file: URL) throws {
        for path in [file.path, file.path + "-wal", file.path + "-shm"] where FileManager.default.fileExists(atPath: path) {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
    }
}
