import Foundation
import GRDB
import HaloKit

/// The JSON form of every stored value. Snapshots are compressed, because a World repeats itself a lot.
enum Codec {
    static func encode<Value: Encodable>(_ value: Value) throws -> Data {
        try HaloJSON.encoder().encode(value)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, _ data: Data) throws -> Value {
        try HaloJSON.decoder().decode(type, from: data)
    }

    static func pack(_ world: World) throws -> Data {
        try (encode(world) as NSData).compressed(using: .lzfse) as Data
    }

    static func unpack(_ data: Data) throws -> World {
        try decode(World.self, (data as NSData).decompressed(using: .lzfse) as Data)
    }

    /// The events of fetched rows, in their order. They decode outside the reader, so a read holds it briefly.
    /// A row that does not decode, after a downgrade or a bad write, is skipped. It stays for diagnostics.
    static func events(_ rows: [StoredEvent]) -> [Event] {
        let decoder = HaloJSON.decoder()
        return rows.compactMap { try? EventPayload.event($0, decoder) }
    }
}

/// Dates are stored as seconds since 1970, so SQLite compares them as numbers.
extension Date {
    var stored: Double { timeIntervalSince1970 }
    init(stored: Double) { self.init(timeIntervalSince1970: stored) }
}

/// The payload column of the events table.
///
/// 1. Since schema v2 it holds a form byte, then the event's time and kind as JSON, deflated when that is shorter.
///    The id, the provider and the subject live in their own columns, so the payload repeats none of them.
/// 2. A v1 row holds the whole event as JSON, so its first byte is `{`. It still reads.
enum EventPayload {
    enum Form: UInt8 {
        case plain = 1
        case deflated = 2
    }

    /// The time stays in the payload as HaloJSON writes it, so a stored event reads back exactly as before.
    struct Body: Codable {
        let at: Date
        let kind: EventKind
    }

    static func make(_ event: Event, _ encoder: JSONEncoder) throws -> Data {
        let json = try encoder.encode(Body(at: event.at, kind: event.kind))
        let deflated = try (json as NSData).compressed(using: .zlib) as Data
        guard deflated.count < json.count else { return Data([Form.plain.rawValue]) + json }
        return Data([Form.deflated.rawValue]) + deflated
    }

    static func event(_ row: StoredEvent, _ decoder: JSONDecoder) throws -> Event {
        let payload = row.payload
        guard let first = payload.first, let form = Form(rawValue: first) else { return try decoder.decode(Event.self, from: payload) }
        let body = try decoder.decode(Body.self, from: json(Data(payload.dropFirst()), form))
        return Event(id: EventID(row.id), at: body.at, provider: ProviderID(row.provider), subject: NodeID(row.subject), kind: body.kind)
    }

    private static func json(_ data: Data, _ form: Form) throws -> Data {
        switch form {
        case .plain: data
        case .deflated: try (data as NSData).decompressed(using: .zlib) as Data
        }
    }
}

/// One stored event as a read fetches it: the columns the payload leaves out, then the payload.
struct StoredEvent: Sendable {
    /// The columns `fetch` reads, with each subject's node id from the subjects table.
    static let select = """
        SELECT e.id, p.raw AS provider, s.raw AS subject, e.payload FROM events e
        JOIN subjects s ON s.n = e.subject JOIN providers p ON p.n = e.provider
        """

    let id: String
    let provider: String
    let subject: String
    let payload: Data

    /// The rows of `select` with the clauses that follow it.
    static func fetch(_ db: Database, _ clauses: String, _ arguments: StatementArguments) throws -> [StoredEvent] {
        try Row.fetchAll(db, sql: select + " " + clauses, arguments: arguments).map {
            StoredEvent(id: $0["id"], provider: $0["provider"], subject: $0["subject"], payload: $0["payload"])
        }
    }
}

/// One row of the events table. It is built outside the writer, so a flush holds the lock for the inserts only.
/// The writer turns the provider and the subject into the ids of their rows (Names).
struct EventRow: Sendable {
    let id: String
    let at: Double
    let provider: String
    let subject: String
    let payload: Data

    init(_ event: Event, _ encoder: JSONEncoder) throws {
        id = event.id.raw
        at = event.at.stored
        provider = event.provider.raw
        subject = event.subject.raw
        payload = try EventPayload.make(event, encoder)
    }

    func arguments(_ providers: [String: Int64], _ subjects: [String: Int64]) -> StatementArguments {
        [id, at, providers[provider] ?? 0, subjects[subject] ?? 0, payload]
    }
}

/// Each provider and each subject is stored once, in its own table. Events name it by its row id, so the events
/// table and its subject index hold a small integer where they held a node id of about 60 characters.
enum Names {
    enum Table: String {
        case subjects, providers
    }

    /// The row id of each name, made for the ones the table lacks.
    static func numbers(_ names: Set<String>, in table: Table, _ db: Database) throws -> [String: Int64] {
        let insert = try db.cachedStatement(sql: "INSERT OR IGNORE INTO \(table.rawValue) (raw) VALUES (?)")
        let select = try db.cachedStatement(sql: "SELECT n FROM \(table.rawValue) WHERE raw = ?")
        var numbers: [String: Int64] = [:]
        for name in names {
            try insert.execute(arguments: [name])
            numbers[name] = try Int64.fetchOne(select, arguments: [name])
        }
        return numbers
    }
}

/// The newest snapshot of a range, with the sequence number of the last event its World holds.
struct SnapshotRow {
    let at: Double
    let through: Int64
    let world: Data

    static func fetch(_ db: Database, _ sql: String, _ arguments: StatementArguments = []) throws -> SnapshotRow? {
        try Row.fetchOne(db, sql: sql, arguments: arguments).map {
            SnapshotRow(at: $0["at"], through: $0["through"], world: $0["world"])
        }
    }
}
