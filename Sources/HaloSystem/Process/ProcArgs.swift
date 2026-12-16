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
    static func parse(_ bytes: ArraySlice<UInt8>) -> ProcArgs? {
        guard bytes.count > 4 else { return nil }
        let argc = bytes.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var cursor = Cursor(rest: bytes.dropFirst(4))
        guard let path = cursor.string() else { return nil }
        cursor.skipZeros()
        let arguments = (0..<max(0, Int(argc))).compactMap { _ in cursor.string() }
        var environment: [String: String] = [:]
        while let entry = cursor.string(), !entry.isEmpty {
            let pair = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            environment[String(pair[0])] = pair.count > 1 ? String(pair[1]) : ""
        }
        return ProcArgs(path: path, arguments: arguments, environment: environment)
    }
}

/// Reads zero-terminated strings off a byte slice.
private struct Cursor {
    var rest: ArraySlice<UInt8>

    mutating func string() -> String? {
        guard !rest.isEmpty else { return nil }
        let end = rest.firstIndex(of: 0) ?? rest.endIndex
        let text = String(decoding: rest[rest.startIndex..<end], as: UTF8.self)
        rest = end < rest.endIndex ? rest[(end + 1)...] : []
        return text
    }

    mutating func skipZeros() {
        rest = rest[(rest.firstIndex { $0 != 0 } ?? rest.endIndex)...]
    }
}
