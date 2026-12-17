import Foundation

/// One session of `claude agents --json --all`.
struct RosterEntry: Sendable, Equatable {
    let session: String
    let pid: Int32?
    let cwd: String?
    let kind: String?
    let name: String?
    let failed: Bool

    /// The entries of the command's output. An entry with no session id is skipped.
    static func entries(_ data: Data) -> [RosterEntry] {
        (JSONValue.parse(data)?.array ?? []).compactMap { item in
            guard let session = item.text("sessionId") else { return nil }
            let failed = item.text("state") == "failed" || item.text("status") == "failed"
            return RosterEntry(
                session: session, pid: item["pid"]?.number.flatMap(pid), cwd: item.text("cwd"),
                kind: item.text("kind"), name: item.text("name"), failed: failed
            )
        }
    }

    /// A process id is a whole number above 0 that fits Int32. Anything else names no process.
    static func pid(_ number: Double) -> Int32? {
        Int32(exactly: number).flatMap { $0 > 0 ? $0 : nil }
    }
}

/// Runs `claude agents --json --all` with fixed arguments, never through a shell (§ Security).
public enum Roster {
    static let arguments = ["agents", "--json", "--all"]
    static let limit: TimeInterval = 10

    public static func run(_ binary: URL) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runAndWait(binary))
            }
        }
    }

    private static func runAndWait(_ binary: URL) -> Data? {
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let stop = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stop)
        let data = try? output.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        stop.cancel()
        return process.terminationStatus == 0 ? data : nil
    }
}
