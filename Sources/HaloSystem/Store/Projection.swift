import Foundation
import GRDB
import HaloKit

/// The tables a snapshot keeps current besides itself: nodes, edges, hourly usage and settings.
/// Each is a cache of the World, so ⌘K, History and Settings read them without a replay.
struct Projection: Sendable {
    private let nodes: [StatementArguments]
    private let edges: [StatementArguments]
    private let usage: [StatementArguments]
    private let settings: [StatementArguments]

    init(_ world: World) throws {
        let encoder = HaloJSON.encoder()
        nodes = try world.nodes.values.map { try Self.row($0, encoder) }
        edges = try world.edges.values.map { try Self.row($0, encoder) }
        usage = world.nodes.values.compactMap { Self.usageRow($0, hour: Self.hour(of: world.at)) }
        settings = try world.settings.map { [$0.key, try encoder.encode($0.value)] }
    }

    func write(_ db: Database) throws {
        try insert(nodes, db, "INSERT OR REPLACE INTO nodes (id, kind, provider, owner, project, name, since, node) VALUES (?, ?, ?, ?, ?, ?, ?, ?)")
        try insert(edges, db, "INSERT OR REPLACE INTO edges (id, source, target, kind, last_at, edge) VALUES (?, ?, ?, ?, ?, ?)")
        try insert(usage, db, "INSERT OR REPLACE INTO usage_hourly (hour, node, model, input, output, cache_read, cache_write, cost) VALUES (?, ?, ?, ?, ?, ?, ?, ?)")
        try insert(settings, db, "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)")
    }

    static func hour(of date: Date) -> Int64 { Int64((date.stored / 3600).rounded(.down)) }

    private func insert(_ rows: [StatementArguments], _ db: Database, _ sql: String) throws {
        let statement = try db.cachedStatement(sql: sql)
        for row in rows { try statement.execute(arguments: row) }
    }

    private static func row(_ node: Node, _ encoder: JSONEncoder) throws -> StatementArguments {
        [node.id.raw, node.kind.rawValue, node.provider.raw, node.owner?.raw, node.project.raw, node.name, node.since.stored, try encoder.encode(node)]
    }

    private static func row(_ edge: Edge, _ encoder: JSONEncoder) throws -> StatementArguments {
        [edge.id.raw, edge.from.raw, edge.to.raw, edge.kind.rawValue, edge.last.stored, try encoder.encode(edge)]
    }

    /// The newest reading of the node in this hour. Tokens and cost are running totals of the session.
    private static func usageRow(_ node: Node, hour: Int64) -> StatementArguments? {
        guard node.facts.tokens != nil || node.facts.cost != nil else { return nil }
        let tokens = node.facts.tokens ?? TokenCount(input: 0, output: 0)
        let cost = node.facts.cost.map { "\($0)" }
        return [hour, node.id.raw, node.facts.model ?? "", tokens.input, tokens.output, tokens.cacheRead, tokens.cacheWrite, cost]
    }
}

/// The running totals of one node and model, as the last snapshot of an hour read them.
public struct UsageHour: Codable, Sendable, Equatable {
    public var hour: Date
    public var node: NodeID
    public var model: String
    public var tokens: TokenCount
    public var cost: Decimal?

    init(_ row: Row) {
        hour = Date(stored: Double(row["hour"] as Int64) * 3600)
        node = NodeID(row["node"] as String)
        model = row["model"]
        tokens = TokenCount(input: row["input"], output: row["output"], cacheRead: row["cache_read"], cacheWrite: row["cache_write"])
        cost = (row["cost"] as String?).flatMap { Decimal(string: $0) }
    }
}

/// How far a transcript file has been read. The inode tells a rotated file from the one that was read.
public struct FileOffset: Codable, Sendable, Equatable {
    public var path: String
    public var inode: UInt64
    public var position: Int64

    public init(path: String, inode: UInt64, position: Int64) {
        self.path = path
        self.inode = inode
        self.position = position
    }
}
