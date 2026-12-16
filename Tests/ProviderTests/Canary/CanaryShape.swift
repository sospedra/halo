import Foundation

// The canary files of this folder use Foundation and Darwin only. scripts/canary compiles them into a
// command line tool with swiftc, and the ProviderTests target compiles them for the tests.

/// A JSON value as Claude Code sent it. The canary reads its keys and types, and a few values.
enum CanaryJSON: Decodable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([CanaryJSON])
    case object([String: CanaryJSON])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let flag = try? container.decode(Bool.self) {
            self = .bool(flag)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let text = try? container.decode(String.self) {
            self = .string(text)
        } else if let items = try? container.decode([CanaryJSON].self) {
            self = .array(items)
        } else {
            self = .object(try container.decode([String: CanaryJSON].self))
        }
    }

    /// Decodes one JSON document. Nil when the bytes are not JSON.
    static func parse(_ data: Data) -> CanaryJSON? {
        try? JSONDecoder().decode(CanaryJSON.self, from: data)
    }

    subscript(key: String) -> CanaryJSON? {
        guard case .object(let fields) = self else { return nil }
        return fields[key]
    }

    var string: String? {
        guard case .string(let text) = self else { return nil }
        return text
    }

    var array: [CanaryJSON]? {
        guard case .array(let items) = self else { return nil }
        return items
    }

    /// The JSON type, as the report names it.
    var typeName: String {
        switch self {
        case .null: "null"
        case .bool: "bool"
        case .number: "number"
        case .string: "string"
        case .array: "array"
        case .object: "object"
        }
    }
}

/// The JSON types at each key path of a payload. Nested keys join with a dot. The items of an array share
/// the path of the array with "[]" added, so `permission_suggestions[].type` is the type of every item.
struct CanaryShape: Equatable, Sendable {
    private(set) var types: [String: Set<String>] = [:]

    init(_ value: CanaryJSON) {
        add(value, at: nil)
    }

    var paths: Set<String> { Set(types.keys) }

    private mutating func add(_ value: CanaryJSON, at path: String?) {
        if let path { types[path, default: []].insert(value.typeName) }
        switch value {
        case .object(let fields):
            for (key, child) in fields { add(child, at: path.map { "\($0).\(key)" } ?? key) }
        case .array(let items):
            for item in items { add(item, at: (path ?? "") + "[]") }
        default:
            break
        }
    }

    /// The shape without the keys inside `tool_input` and `tool_response`, for a tool no fixture holds.
    func withoutToolFields() -> CanaryShape {
        var shape = self
        shape.types = types.filter { path, _ in !Self.isToolField(path) }
        return shape
    }

    static func isToolField(_ path: String) -> Bool {
        let top = Self.top(of: path)
        return top != path && ["tool_input", "tool_response"].contains(top)
    }

    /// The first key of a path.
    static func top(of path: String) -> String {
        String(path.prefix { $0 != "." && $0 != "[" })
    }

    /// The path one level up, or nil for a key at the top.
    static func parent(of path: String) -> String? {
        if path.hasSuffix("[]") { return String(path.dropLast(2)) }
        guard let dot = path.lastIndex(of: ".") else { return nil }
        return String(path[..<dot])
    }
}

/// One hook payload: its event, the tool it names, and its shape.
struct CanarySample: Sendable {
    let event: String
    let tool: String?
    let shape: CanaryShape

    init?(_ payload: CanaryJSON) {
        guard let event = payload["hook_event_name"]?.string else { return nil }
        self.event = event
        tool = payload["tool_name"]?.string
        shape = CanaryShape(payload)
    }

    /// "PreToolUse(Bash)", or the event alone.
    var subject: String {
        tool.map { "\(event)(\($0))" } ?? event
    }
}
