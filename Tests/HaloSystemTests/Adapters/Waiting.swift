import Darwin
import Foundation

/// Collects the values of a stream, so a test can wait for one that matches.
actor Collected<Element: Sendable> {
    private(set) var values: [Element] = []

    init(_ stream: AsyncStream<Element>) {
        Task { await self.read(stream) }
    }

    private func read(_ stream: AsyncStream<Element>) async {
        for await value in stream { values.append(value) }
    }

    /// The first value that matches, or nil when none arrives within `limit`.
    func first(within limit: Duration, where matches: @Sendable (Element) -> Bool) async -> Element? {
        let deadline = ContinuousClock.now + limit
        while ContinuousClock.now < deadline {
            if let hit = values.first(where: matches) { return hit }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return values.first(where: matches)
    }
}

/// A port no process listens on right now, picked by the kernel.
func freePort(type: Int32 = SOCK_STREAM) -> UInt16 {
    let descriptor = socket(AF_INET, type, 0)
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
            bind(descriptor, raw, length)
            return getsockname(descriptor, raw, &length)
        }
    }
    return UInt16(bigEndian: address.sin_port)
}

/// Runs a command to its end and returns what it printed.
@discardableResult
func runCommand(_ executable: String, _ arguments: [String], environment: [String: String] = [:]) throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// A fresh empty folder under the temporary folder.
func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "halo-1e-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard let real = realpath(folder.path, nil) else { return folder }
    defer { free(real) }
    return URL(filePath: String(cString: real))
}

/// The Fixtures folder of this checkout. This file is Tests/HaloSystemTests/Adapters/Waiting.swift.
let fixtures = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Fixtures")
