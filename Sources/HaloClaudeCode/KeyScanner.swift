import Foundation

/// The values of a few top-level keys of one JSON line, as byte ranges. Nothing is decoded until asked.
struct ScannedKeys: Sendable {
    let line: Data
    let spans: [String: Range<Int>]

    func raw(_ key: String) -> Data? {
        guard let span = spans[key] else { return nil }
        let start = line.startIndex
        return line[(start + span.lowerBound)..<(start + span.upperBound)]
    }

    func string(_ key: String) -> String? {
        guard let raw = raw(key), raw.first == Byte.quote, raw.count >= 2 else { return nil }
        guard raw.contains(Byte.backslash) else { return String(decoding: raw.dropFirst().dropLast(), as: UTF8.self) }
        return try? JSONDecoder().decode(String.self, from: raw)
    }

    func value(_ key: String) -> JSONValue? {
        raw(key).flatMap(JSONValue.parse)
    }

    /// Scans the object value of a key for its own keys.
    func keys(_ key: String, _ inner: Set<String>) -> ScannedKeys? {
        guard let raw = raw(key), raw.first == Byte.openBrace else { return nil }
        return KeyScanner.scan(raw, keys: inner)
    }
}

enum Byte {
    static let quote: UInt8 = 0x22
    static let backslash: UInt8 = 0x5C
    static let openBrace: UInt8 = 0x7B
    static let closeBrace: UInt8 = 0x7D
    static let openBracket: UInt8 = 0x5B
    static let closeBracket: UInt8 = 0x5D
    static let colon: UInt8 = 0x3A
    static let comma: UInt8 = 0x2C
    static let newline: UInt8 = 0x0A
    static let spaces: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
}

/// C4: scans each line for the few keys needed, in one pass, without decoding the body.
enum KeyScanner {
    static func scan(_ line: Data, keys: Set<String>) -> ScannedKeys {
        let spans = line.withUnsafeBytes { bytes in
            var walker = Walker(bytes: bytes, wanted: keys)
            return walker.run()
        }
        return ScannedKeys(line: line, spans: spans)
    }
}

/// One pass over the bytes of a JSON object, at its top level only.
private struct Walker {
    let bytes: UnsafeRawBufferPointer
    let wanted: Set<String>
    var index = 0

    mutating func run() -> [String: Range<Int>] {
        var found: [String: Range<Int>] = [:]
        skip(Byte.spaces)
        guard peek() == Byte.openBrace else { return found }
        index += 1
        while found.count < wanted.count, let key = readKey() {
            let start = index
            guard skipValue() else { break }
            if wanted.contains(key) { found[key] = start..<index }
        }
        return found
    }

    private func peek() -> UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private mutating func skip(_ set: Set<UInt8>) {
        while let byte = peek(), set.contains(byte) { index += 1 }
    }

    /// Reads `"key":` and stops at the start of the value. Nil at the end of the object.
    private mutating func readKey() -> String? {
        skip(Byte.spaces.union([Byte.comma]))
        guard peek() == Byte.quote else { return nil }
        let start = index + 1
        guard skipString() else { return nil }
        let key = String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<(index - 1)]), as: UTF8.self)
        skip(Byte.spaces)
        guard peek() == Byte.colon else { return nil }
        index += 1
        skip(Byte.spaces)
        return key
    }

    private mutating func skipValue() -> Bool {
        switch peek() {
        case Byte.quote: skipString()
        case Byte.openBrace, Byte.openBracket: skipNested()
        case nil: false
        default: skipLiteral()
        }
    }

    /// From an opening quote to just past its closing quote.
    private mutating func skipString() -> Bool {
        index += 1
        while let byte = peek() {
            switch byte {
            case Byte.backslash: index += 2
            case Byte.quote:
                index += 1
                return true
            default: index += 1
            }
        }
        return false
    }

    private mutating func skipNested() -> Bool {
        var depth = 0
        while let byte = peek() {
            switch byte {
            case Byte.quote:
                guard skipString() else { return false }
                continue
            case Byte.openBrace, Byte.openBracket: depth += 1
            case Byte.closeBrace, Byte.closeBracket: depth -= 1
            default: break
            }
            index += 1
            if depth == 0 { return true }
        }
        return false
    }

    private mutating func skipLiteral() -> Bool {
        let ends: Set<UInt8> = Byte.spaces.union([Byte.comma, Byte.closeBrace, Byte.closeBracket])
        while let byte = peek(), !ends.contains(byte) { index += 1 }
        return true
    }
}
