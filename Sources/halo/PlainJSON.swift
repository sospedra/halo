import Foundation

/// A strict reader of one JSON document (RFC 8259). It checks and keeps nothing. What it accepts, JSONDecoder reads,
/// and the halo command writes back with every key and value. Foundation's readers also take trailing commas and
/// repeated keys, so the command checks first. A leading byte order mark is allowed.
/// HaloClaudeCode keeps the same reader for the files it writes.
struct PlainJSON {
    struct Flaw: Error {
        let text: String
    }

    static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])

    private let bytes: [UInt8]
    private var index = 0

    static func check(_ data: Data) throws(Flaw) {
        let body = data.starts(with: byteOrderMark) ? data.dropFirst(3) : data[...]
        var reader = PlainJSON(bytes: Array(body))
        try reader.value()
        reader.skipBlanks()
        guard reader.index == reader.bytes.count else { throw reader.flaw("has text after the end of the JSON") }
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private mutating func value() throws(Flaw) {
        switch try next() {
        case UInt8(ascii: "{"): try object()
        case UInt8(ascii: "["): try array()
        case UInt8(ascii: "\""): _ = try string()
        case UInt8(ascii: "t"): try word("true")
        case UInt8(ascii: "f"): try word("false")
        case UInt8(ascii: "n"): try word("null")
        default: try number()
        }
    }

    private mutating func object() throws(Flaw) {
        index += 1
        var keys: Set<String> = []
        guard try !closes("}") else { return }
        repeat {
            guard try next() == UInt8(ascii: "\"") else { throw flaw("has a key that is not in double quotes") }
            let key = try string()
            guard keys.insert(key).inserted else { throw flaw("repeats the key \"\(key)\"") }
            guard try next() == UInt8(ascii: ":") else { throw flaw("has no colon after a key") }
            index += 1
            try value()
        } while try separates("}")
    }

    private mutating func array() throws(Flaw) {
        index += 1
        guard try !closes("]") else { return }
        repeat { try value() } while try separates("]")
    }

    /// True, past the bracket, when the next byte closes an empty object or array.
    private mutating func closes(_ bracket: Unicode.Scalar) throws(Flaw) -> Bool {
        guard try next() == UInt8(ascii: bracket) else { return false }
        index += 1
        return true
    }

    /// After a member: true past a comma, false past the closing bracket. A comma right before the bracket is a flaw.
    private mutating func separates(_ bracket: Unicode.Scalar) throws(Flaw) -> Bool {
        let byte = try next()
        index += 1
        if byte == UInt8(ascii: bracket) { return false }
        guard byte == UInt8(ascii: ",") else { throw flaw("has a missing comma or bracket") }
        guard try next() != UInt8(ascii: bracket) else { throw flaw("has a comma before a closing bracket") }
        return true
    }

    /// The text of a string, read from its opening quote to past its closing quote. Escapes are decoded for keys only.
    private mutating func string() throws(Flaw) -> String {
        let start = index
        index += 1
        while try byte() != UInt8(ascii: "\"") {
            guard bytes[index] >= 0x20 else { throw flaw("has a control character inside a text") }
            index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
        }
        index += 1
        let raw = Data(bytes[start..<index])
        let inner = String(decoding: raw.dropFirst().dropLast(), as: UTF8.self)
        guard raw.contains(UInt8(ascii: "\\")) else { return inner }
        return (try? JSONDecoder().decode(String.self, from: raw)) ?? inner
    }

    private mutating func word(_ text: String) throws(Flaw) {
        let end = index + text.utf8.count
        guard end <= bytes.count, bytes[index..<end].elementsEqual(text.utf8) else { throw flaw("has a word that is not JSON") }
        index = end
    }

    /// A number in JSON's grammar that the command can write back with the same value: 15 significant digits at most.
    private mutating func number() throws(Flaw) {
        let start = index
        while index < bytes.count, "+-.eE0123456789".utf8.contains(bytes[index]) { index += 1 }
        let token = String(decoding: bytes[start..<index], as: UTF8.self)
        guard token.wholeMatch(of: /-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) != nil else {
            throw index == bytes.count ? endsEarly() : flaw("has text that is not JSON")
        }
        guard Self.keepsExactly(token) else { throw flaw("has a number that Halo cannot write back exactly") }
    }

    static func keepsExactly(_ token: String) -> Bool {
        let mantissa = token.prefix { $0 != "e" && $0 != "E" }.filter(\.isNumber)
        let significant = mantissa.drop { $0 == "0" }.reversed().drop { $0 == "0" }
        guard let value = Double(token), value.isFinite, value != 0 || significant.isEmpty else { return false }
        return significant.count <= 15
    }

    /// The next byte that is not a blank. A comment is a flaw, and so is the end of the file.
    private mutating func next() throws(Flaw) -> UInt8 {
        skipBlanks()
        let byte = try byte()
        guard byte != UInt8(ascii: "/") else { throw flaw("has a comment, which plain JSON does not allow") }
        return byte
    }

    private func byte() throws(Flaw) -> UInt8 {
        guard index < bytes.count else { throw endsEarly() }
        return bytes[index]
    }

    private mutating func skipBlanks() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    /// A flaw at the current byte, with its line.
    private func flaw(_ text: String) -> Flaw {
        Flaw(text: "line \(line) \(text)")
    }

    private func endsEarly() -> Flaw {
        Flaw(text: "it ends early on line \(line), as a file cut short or still being saved does")
    }

    private var line: Int {
        1 + bytes[..<min(index, bytes.count)].count { $0 == 0x0A }
    }
}
