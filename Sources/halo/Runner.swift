import Foundation

/// Runs a program and waits for it, up to its timeout.
enum Runner {
    /// Output goes to a temporary file, so a program that writes much never blocks on a full pipe.
    @Sendable static func run(_ request: Run) -> RunResult? {
        let file = FileManager.default.temporaryDirectory.appending(path: "halo-run-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
              let output = try? FileHandle(forWritingTo: file) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = request.program
        process.arguments = request.arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard let status = wait(for: process, request) else { return nil }
        try? output.close()
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return RunResult(status: status, output: text)
    }

    private static func wait(for process: Process, _ request: Run) -> Int32? {
        let input = Pipe()
        let done = DispatchSemaphore(value: 0)
        process.standardInput = input
        process.terminationHandler = { _ in done.signal() }
        guard (try? process.run()) != nil else { return nil }
        try? input.fileHandleForWriting.write(contentsOf: request.input)
        try? input.fileHandleForWriting.close()
        guard done.wait(timeout: .now() + request.timeout) == .success else {
            process.terminate()
            return nil
        }
        return process.terminationStatus
    }
}

/// Asks the hook server's health route, GET /h/<token> on 127.0.0.1, and times the answer.
enum HealthProbe {
    @Sendable static func get(_ address: HookAddress) -> Probe? {
        let clock = ContinuousClock()
        let start = clock.now
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var wait = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        guard dial(descriptor, port: address.port) else { return nil }
        let request = "GET /h/\(address.token) HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"
        let bytes = Array(request.utf8)
        guard write(descriptor, bytes, bytes.count) == bytes.count, let status = statusCode(descriptor) else { return nil }
        return Probe(status: status, elapsed: clock.now - start)
    }

    private static func dial(_ descriptor: Int32, port: UInt16) -> Bool {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = in_addr_t(0x7F00_0001).bigEndian
        let status = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return status == 0
    }

    /// The status code of the first response line, such as 200 in "HTTP/1.1 200 OK".
    private static func statusCode(_ descriptor: Int32) -> Int? {
        var buffer = [UInt8](repeating: 0, count: 512)
        let count = read(descriptor, &buffer, buffer.count)
        guard count > 0 else { return nil }
        let line = String(decoding: buffer.prefix(count), as: UTF8.self).prefix { $0 != "\r" && $0 != "\n" }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/") else { return nil }
        return Int(parts[1])
    }
}
