import Foundation

/// C4: a line over 1 MB keeps its keys and skips its body. The line streams through byte by byte, and every
/// value that grows past `valueLimit` bytes, such as a long text or a large tool result, turns into null.
/// The keys before and after it stay readable, and the line never holds more than `lineLimit` bytes.
struct LineSlimmer {
    static let lineLimit = 1 << 20
    static let valueLimit = 64 * 1024
    private static let null = Array("null".utf8)

    private var kept: [UInt8] = []
    private var opened: [Int] = []          // where each open object or array starts in `kept`, outermost first
    private var text: Int?                  // where the open string starts in `kept`
    private var escaped = false
    private var skip: Skip?
    private var overflow = false

    /// The slim line, or nil when its keys alone pass `lineLimit`.
    var line: Data? { overflow ? nil : Data(kept) }

    mutating func feed(_ bytes: UnsafeRawBufferPointer) {
        for byte in bytes where !overflow { step(byte) }
    }

    private mutating func step(_ byte: UInt8) {
        guard skip == nil else { return skipping(byte) }
        if text == nil { keepOutside(byte) } else { keepInString(byte) }
        trimIfLong()
    }

    private mutating func keepOutside(_ byte: UInt8) {
        switch byte {
        case Byte.quote: text = kept.count
        case Byte.openBrace, Byte.openBracket: opened.append(kept.count)
        case Byte.closeBrace, Byte.closeBracket: _ = opened.popLast()
        default: break
        }
        kept.append(byte)
    }

    private mutating func keepInString(_ byte: UInt8) {
        kept.append(byte)
        guard !escaped else { return escaped = false }
        switch byte {
        case Byte.backslash: escaped = true
        case Byte.quote: text = nil
        default: break
        }
    }

    /// Cuts the innermost open value once it passes `valueLimit`: the open string, else the innermost object
    /// or array. An outer value grows only by inner values that stay. The line's own object is never cut.
    private mutating func trimIfLong() {
        defer { overflow = kept.count > Self.lineLimit }
        let threshold = kept.count - Self.valueLimit
        if let start = text, start < threshold { return cut(at: start, Skip(depth: 0, inString: true, escaped: escaped)) }
        guard opened.count > 1, let start = opened.last, start < threshold else { return }
        opened.removeLast()
        cut(at: start, Skip(depth: 1, inString: text != nil, escaped: escaped))
    }

    private mutating func cut(at start: Int, _ rest: Skip) {
        skip = rest
        kept.removeSubrange(start...)
        text = nil
        escaped = false
    }

    private mutating func skipping(_ byte: UInt8) {
        skip?.read(byte)
        guard skip?.isDone == true else { return }
        skip = nil
        kept += Self.null
    }
}

/// The rest of a value too long to keep: the containers it still has open, and where it stands in a string.
private struct Skip {
    var depth: Int
    var inString: Bool
    var escaped: Bool

    var isDone: Bool { depth == 0 && !inString }

    mutating func read(_ byte: UInt8) {
        guard !inString else { return readString(byte) }
        switch byte {
        case Byte.quote: inString = true
        case Byte.openBrace, Byte.openBracket: depth += 1
        case Byte.closeBrace, Byte.closeBracket: depth -= 1
        default: break
        }
    }

    private mutating func readString(_ byte: UInt8) {
        guard !escaped else { return escaped = false }
        switch byte {
        case Byte.backslash: escaped = true
        case Byte.quote: inString = false
        default: break
        }
    }
}

/// Cuts chunks into lines and parses each line as it completes, so a read holds parsed lines, never the file.
/// Only the new chunk is searched for newlines. A line past `LineSlimmer.lineLimit` goes through a LineSlimmer.
struct LineCutter {
    private(set) var parsed: [TranscriptLine] = []
    private(set) var complete: UInt64 = 0            // bytes up to the end of the last complete line
    private var seen: UInt64 = 0
    private var pending = Data()
    private var slimmer: LineSlimmer?

    mutating func take(_ chunk: UnsafeRawBufferPointer) {
        let base = seen
        seen += UInt64(chunk.count)
        var from = 0
        while let newline = Self.newline(in: chunk, from: from) {
            add(UnsafeRawBufferPointer(rebasing: chunk[from..<newline]))
            endLine()
            from = newline + 1
            complete = base + UInt64(from)
        }
        add(UnsafeRawBufferPointer(rebasing: chunk[from...]))
    }

    private static func newline(in chunk: UnsafeRawBufferPointer, from: Int) -> Int? {
        guard from < chunk.count, let base = chunk.baseAddress,
              let found = memchr(base + from, Int32(Byte.newline), chunk.count - from) else { return nil }
        return base.distance(to: UnsafeRawPointer(found))
    }

    private mutating func add(_ bytes: UnsafeRawBufferPointer) {
        guard slimmer == nil else {
            slimmer?.feed(bytes)
            return
        }
        pending.append(contentsOf: bytes)
        guard pending.count > LineSlimmer.lineLimit else { return }
        var slim = LineSlimmer()
        pending.withUnsafeBytes { slim.feed($0) }
        slimmer = slim
        pending.removeAll()
    }

    private mutating func endLine() {
        let line = slimmer.map(\.line) ?? pending
        slimmer = nil
        pending.removeAll(keepingCapacity: true)
        guard let line, !line.isEmpty, let line = TranscriptLine.parse(line) else { return }
        parsed.append(line)
    }
}
