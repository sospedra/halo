import Darwin
import Foundation

/// The executable path, arguments and environment of a process, from sysctl KERN_PROCARGS2.
struct ProcArgs: Equatable, Sendable {
    var path: String
    var arguments: [String]
    var environment: [String: String]

    /// Reads one process. Fails for a process of another user or one that is gone.
    static func read(pid: Int32, into buffer: inout [UInt8]) -> ProcArgs? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        let status = buffer.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) }
        guard status == 0 else { return nil }
        return parse(buffer[0..<size])
    }

    /// The largest buffer KERN_PROCARGS2 can fill.
    static func bufferSize() -> Int {
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var largest: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctl(&mib, 2, &largest, &size, nil, 0) == 0, largest > 0 else { return 1 << 20 }
        return Int(largest)
    }

    /// The layout: argc, the executable path, zero padding, argc arguments, then environment strings up to an empty one.
    /// The tracker reads every new process of the Mac, so the fields are cut straight from the bytes.
    static func parse(_ bytes: ArraySlice<UInt8>) -> ProcArgs? {
        guard bytes.count > 4 else { return nil }
        return bytes.withUnsafeBytes { raw in
            let argc = raw.loadUnaligned(as: Int32.self)
            var fields = Fields(rest: UnsafeRawBufferPointer(rebasing: raw.dropFirst(4)))
            guard let path = fields.string() else { return nil }
            fields.skipZeros()
            let arguments = (0..<max(0, Int(argc))).compactMap { _ in fields.string() }
            return ProcArgs(path: path, arguments: arguments, environment: fields.environment())
        }
    }
}

/// Reads zero-terminated fields off the bytes of KERN_PROCARGS2.
private struct Fields {
    static let equals = Int32(UInt8(ascii: "="))

    var rest: UnsafeRawBufferPointer

    /// The bytes up to the next zero, which it steps over. Nil at the end.
    mutating func next() -> UnsafeRawBufferPointer? {
        guard let base = rest.baseAddress, !rest.isEmpty else { return nil }
        let length = memchr(base, 0, rest.count).map { base.distance(to: UnsafeRawPointer($0)) } ?? rest.count
        let field = UnsafeRawBufferPointer(rebasing: rest[..<length])
        rest = UnsafeRawBufferPointer(rebasing: rest[min(length + 1, rest.count)...])
        return field
    }

    mutating func string() -> String? {
        next().map { String(decoding: $0, as: UTF8.self) }
    }

    mutating func skipZeros() {
        rest = UnsafeRawBufferPointer(rebasing: rest[(rest.firstIndex { $0 != 0 } ?? rest.endIndex)...])
    }

    /// "NAME=value" strings up to an empty one. A string with no "=" is a name with an empty value.
    mutating func environment() -> [String: String] {
        var environment: [String: String] = [:]
        while let entry = next(), let base = entry.baseAddress, !entry.isEmpty {
            let name = memchr(base, Self.equals, entry.count).map { base.distance(to: UnsafeRawPointer($0)) } ?? entry.count
            let value = entry[min(name + 1, entry.count)...]
            environment[String(decoding: entry[..<name], as: UTF8.self)] = String(decoding: value, as: UTF8.self)
        }
        return environment
    }
}
