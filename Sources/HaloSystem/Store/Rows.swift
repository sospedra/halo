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

    static func events(_ payloads: [Data]) throws -> [Event] {
        let decoder = HaloJSON.decoder()
        return try payloads.map { try decoder.decode(Event.self, from: $0) }
    }
}

/// Dates are stored as seconds since 1970, so SQLite compares them as numbers.
extension Date {
    var stored: Double { timeIntervalSince1970 }
    init(stored: Double) { self.init(timeIntervalSince1970: stored) }
}

/// One row of the events table. It is built outside the writer, so a flush holds the lock for the inserts only.
struct EventRow: Sendable {
    let id: String
    let at: Double
    let provider: String
    let subject: String
    let kind: String
    let payload: Data

    init(_ event: Event, _ encoder: JSONEncoder) throws {
        id = event.id.raw
        at = event.at.stored
        provider = event.provider.raw
        subject = event.subject.raw
        kind = event.kind.name
        payload = try encoder.encode(event)
    }

    var arguments: StatementArguments { [id, at, provider, subject, kind, payload] }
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
