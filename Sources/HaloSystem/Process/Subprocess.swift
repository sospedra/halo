import Foundation

/// What a finished command printed on standard output, and its exit code.
public struct CommandOutput: Sendable, Equatable {
    public var status: Int32
    public var output: Data

    public init(status: Int32, output: Data) {
        self.status = status
        self.output = output
    }

    /// The output as text, without the trailing newline.
    public var text: String {
        String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}

/// Runs one executable with fixed arguments. Never through a shell.
public protocol CommandRunner: Sendable {
    /// Nil when the executable cannot start, or a signal ended it, such as the timeout.
    func run(_ executable: URL, _ arguments: [String], in folder: URL?) async -> CommandOutput?
}

/// The real runner: Foundation's Process, standard error discarded, killed after `timeout`.
public struct Subprocess: CommandRunner {
    public var timeout: Duration

    public init(timeout: Duration = .seconds(10)) {
        self.timeout = timeout
    }

    public func run(_ executable: URL, _ arguments: [String], in folder: URL?) async -> CommandOutput? {
        let process = Running(executable, arguments, in: folder)
        guard process.start() else { return nil }
        let stop = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds(timeout), execute: stop)
        let output = await process.finish()
        stop.cancel()
        return output
    }

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}

/// One started process. Process is not Sendable, so this box keeps it in one place.
private final class Running: @unchecked Sendable {
    private let process = Process()
    private let pipe = Pipe()

    init(_ executable: URL, _ arguments: [String], in folder: URL?) {
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
    }

    func start() -> Bool {
        (try? process.run()) != nil
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    /// Reads standard output to its end on a background thread, then waits for the exit.
    func finish() async -> CommandOutput? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let data = self.pipe.fileHandleForReading.readDataToEndOfFile()
                self.process.waitUntilExit()
                let exited = self.process.terminationReason == .exit
                continuation.resume(returning: exited ? CommandOutput(status: self.process.terminationStatus, output: data) : nil)
            }
        }
    }
}
