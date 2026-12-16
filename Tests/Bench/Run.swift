import Foundation

/// Child processes with a time limit. Their stderr goes to a log file, so the report keeps one line per budget.
enum Run {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static let env = URL(filePath: "/usr/bin/env")

    /// Runs to the end with stdout and stderr in the log. Throws when it fails or runs past the limit.
    static func logged(_ executable: URL, _ arguments: [String], log: URL, in folder: URL, timeout: Duration) async throws {
        let handle = try append(to: log)
        defer { try? handle.close() }
        let process = make(executable, arguments, in: folder)
        process.standardOutput = handle
        process.standardError = handle
        try await finish(process, timeout: timeout, describing: arguments, log: log)
    }

    /// Runs to the end and returns its stdout. Its stderr goes to the log.
    static func capture(_ executable: URL, _ arguments: [String], log: URL, in folder: URL, timeout: Duration) async throws -> Data {
        let handle = try append(to: log)
        defer { try? handle.close() }
        let process = make(executable, arguments, in: folder)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = handle
        let reader = Task.detached { (try? pipe.fileHandleForReading.readToEnd()) ?? Data() }
        try await finish(process, timeout: timeout, describing: arguments, log: log)
        return await reader.value
    }

    /// A short command whose stdout is the answer, such as `du`.
    static func now(_ executable: URL, _ arguments: [String]) throws -> String {
        let process = make(executable, arguments, in: URL(filePath: "/"))
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func make(_ executable: URL, _ arguments: [String], in folder: URL) -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = folder
        return process
    }

    private static func finish(_ process: Process, timeout: Duration, describing arguments: [String], log: URL) async throws {
        let ended = AsyncStream<Void> { continuation in
            process.terminationHandler = { _ in continuation.finish() }
        }
        try process.run()
        let limit = Task {
            try await Task.sleep(for: timeout)
            process.terminate()
        }
        for await _ in ended {}
        limit.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let what = arguments.prefix(4).joined(separator: " ")
            throw Failure(description: "\(what) failed (\(process.terminationStatus)): \(lastLine(of: log))")
        }
    }

    private static func append(to log: URL) throws -> FileHandle {
        if !FileManager.default.fileExists(atPath: log.path) {
            try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: log.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        return handle
    }

    static func lastLine(of log: URL) -> String {
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "see \(log.lastPathComponent)"
    }
}
