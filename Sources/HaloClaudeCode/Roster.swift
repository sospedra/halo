import Foundation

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
