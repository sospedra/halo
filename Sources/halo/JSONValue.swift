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

/// What a JSON file holds: nothing, an object, or text that is not one plain JSON object.
enum JSONFile: Equatable {
    case missing
    case broken
    case object([String: JSONValue])

    var fields: [String: JSONValue] {
        guard case .object(let fields) = self else { return [:] }
        return fields
    }

    /// A file with a comment, a trailing comma, a repeated key or a cut-short end is broken: the command never
    /// writes it back, because it would lose a byte of it.
    static func read(_ url: URL) -> JSONFile {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url), (try? PlainJSON.check(data)) != nil else { return .broken }
        guard let fields = (try? JSONDecoder().decode(JSONValue.self, from: data))?.object else { return .broken }
        return .object(fields)
    }

    /// The one writer of the halo command, in the form the provider writes: sorted keys, two-space indent.
    /// 1. A linked file, as dotfile tools make, stays a link: the write goes to the file it points to.
    /// 2. It writes only over a file that reads as plain JSON and is writable. The file keeps its mode and its byte order mark.
    /// 3. The new text goes to a temporary file in the same folder, which then replaces the file in one rename.
    static func write(_ fields: [String: JSONValue], to link: URL) throws {
        let url = link.resolvingSymlinksInPath()
        let current = try existing(url)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let mark = current?.starts(with: PlainJSON.byteOrderMark) == true ? PlainJSON.byteOrderMark : Data()
        let data = try mark + encoder.encode(JSONValue.object(fields)) + Data("\n".utf8)
        let mode = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
        try replace(url, with: data, mode: mode ?? 0o644)
    }

    /// The bytes of the file Halo may write over, or nil when there is none.
    private static func existing(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        guard (try? PlainJSON.check(data)) != nil else { throw JSONFileError.notPlainJSON(url.lastPathComponent) }
        guard FileManager.default.isWritableFile(atPath: url.path) else { throw JSONFileError.readOnly(url.lastPathComponent) }
        return data
    }

    /// Writes a temporary file beside `url`, open only to its owner until it takes `mode`, then renames it over `url`.
    private static func replace(_ url: URL, with data: Data, mode: Int) throws {
        let temporary = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).halo-\(UUID().uuidString)")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { unlink(temporary.path) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        guard fchmod(descriptor, mode_t(mode)) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try handle.synchronize()
        try handle.close()
        guard rename(temporary.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

/// Why the halo command wrote nothing to a JSON file.
enum JSONFileError: Error, Equatable, LocalizedError {
    case notPlainJSON(String)
    case readOnly(String)

    var errorDescription: String? {
        switch self {
        case .notPlainJSON(let name): "\(name) is not plain JSON, so Halo left it as it is"
        case .readOnly(let name): "\(name) is read-only, so Halo left it as it is"
        }
    }
}
