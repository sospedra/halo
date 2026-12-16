import Foundation

/// A JSON value from a settings or config file. A field Halo does not know is kept as is.
enum JSONValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let flag = try? container.decode(Bool.self) { self = .bool(flag); return }
        if let number = try? container.decode(Double.self) { self = .number(number); return }
        if let text = try? container.decode(String.self) { self = .string(text); return }
        if let items = try? container.decode([JSONValue].self) { self = .array(items); return }
        self = .object(try container.decode([String: JSONValue].self))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let flag): try container.encode(flag)
        case .number(let number) where number.rounded() == number && abs(number) < 1e15: try container.encode(Int64(number))
        case .number(let number): try container.encode(number)
        case .string(let text): try container.encode(text)
        case .array(let items): try container.encode(items)
        case .object(let fields): try container.encode(fields)
        }
    }

    subscript(key: String) -> JSONValue? {
        object?[key]
    }

    var string: String? {
        guard case .string(let text) = self else { return nil }
        return text
    }

    var bool: Bool? {
        guard case .bool(let flag) = self else { return nil }
        return flag
    }

    var array: [JSONValue]? {
        guard case .array(let items) = self else { return nil }
        return items
    }

    var object: [String: JSONValue]? {
        guard case .object(let fields) = self else { return nil }
        return fields
    }
}

/// What a JSON file holds: nothing, an object, or text that is not a JSON object.
enum JSONFile: Equatable {
    case missing
    case broken
    case object([String: JSONValue])

    var fields: [String: JSONValue] {
        guard case .object(let fields) = self else { return [:] }
        return fields
    }

    static func read(_ url: URL) -> JSONFile {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .broken }
        guard let fields = (try? JSONDecoder().decode(JSONValue.self, from: data))?.object else { return .broken }
        return .object(fields)
    }

    /// Writes in one step and keeps the file mode, in the form the provider writes: sorted keys, two-space indent.
    /// A linked file, as dotfile tools make, stays a link: the write goes to the file it points to.
    static func write(_ fields: [String: JSONValue], to link: URL) throws {
        let url = link.resolvingSymlinksInPath()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(JSONValue.object(fields)) + Data("\n".utf8)
        let manager = FileManager.default
        let mode = (try? manager.attributesOfItem(atPath: url.path))?[.posixPermissions]
        try data.write(to: url, options: .atomic)
        if let mode { try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
    }
}
