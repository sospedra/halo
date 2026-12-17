import Foundation
import HaloKit

/// One run of the claude command: the binary, its arguments, and the folder it runs in.
public struct ClaudeRun: Sendable, Equatable {
    public let binary: URL
    public let arguments: [String]
    public let folder: URL

    public init(binary: URL, arguments: [String], folder: URL) {
        self.binary = binary
        self.arguments = arguments
        self.folder = folder
    }
}

/// How the run ended: the exit status and what the command printed.
public struct ClaudeRunResult: Sendable, Equatable {
    public let status: Int32
    public let output: String

    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }

    /// The last line the command printed, or its exit status.
    var reason: String {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.last { !$0.isEmpty } ?? "claude ended with status \(status)"
    }
}

/// Runs the claude command for start and resume. Tests swap it with `ClaudeRunner.$current.withValue(_:operation:)`,
/// so they never start a real session.
public struct ClaudeRunner: Sendable {
    public var run: @Sendable (ClaudeRun) async -> ClaudeRunResult

    public init(run: @escaping @Sendable (ClaudeRun) async -> ClaudeRunResult) {
        self.run = run
    }

    public static let live = ClaudeRunner(run: LaunchProcess.run)

    @TaskLocal public static var current = ClaudeRunner.live
}

/// The arguments of decision 9.10. Resume takes no other flag, because any extra flag starts a copy.
enum LaunchArguments {
    static func start(prompt: String, name: String?) -> [String] {
        let named = name.flatMap { $0.isEmpty ? nil : ["--name", $0] } ?? []
        return ["--bg"] + named + ["--", prompt]
    }

    /// A prompt that starts with a dash would read as an option, and `--` starts a copy (M0 fact 10).
    /// A leading space keeps it an argument.
    static func resume(_ session: String, prompt: String?) -> [String] {
        ["--resume", session, "--bg"] + (prompt.map { [$0.hasPrefix("-") ? " " + $0 : $0] } ?? [])
    }
}

extension ClaudeCodeProvider {
    /// `claude --bg --name <name> -- "<prompt>"` in the project folder.
    func performStart(_ project: ProjectID, prompt: String, name: String?) async -> CommandResult {
        guard capabilities.contains(.start) else { return .unsupported }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: project.raw, isDirectory: &isFolder), isFolder.boolValue else {
            return .refused("The folder \(project.raw) does not exist.")
        }
        return await launch(LaunchArguments.start(prompt: prompt, name: name), in: URL(filePath: project.raw))
    }

    /// `claude --resume <id> --bg "<prompt>"` in the session's folder.
    func performResume(_ node: NodeID, prompt: String?) async -> CommandResult {
        guard capabilities.contains(.resume) else { return .unsupported }
        guard let session = Nodes.sessionID(of: node) else { return .refused("Only a session can resume.") }
        guard let folder = sessionFolder(session) else { return .refused("Halo cannot find the folder of this session.") }
        return await launch(LaunchArguments.resume(session, prompt: prompt), in: folder)
    }

    private func launch(_ arguments: [String], in folder: URL) async -> CommandResult {
        guard let binary = options.paths.binary else { return .refused("Claude Code is not installed.") }
        let result = await ClaudeRunner.current.run(ClaudeRun(binary: binary, arguments: arguments, folder: folder))
        return result.status == 0 ? .done : .refused(result.reason)
    }

    /// The folder a session runs in: from its session file while it lives, else from the first cwd of its transcript.
    func sessionFolder(_ session: String) -> URL? {
        let record = SessionFileRecord.all(in: options.paths.sessionsFolder).first { $0.sessionId == session }
        let path = record?.cwd ?? sessionFile(session).flatMap(Self.firstFolder)
        return path.map { URL(filePath: $0) }
    }

    static func firstFolder(_ transcript: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: transcript) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: TranscriptHead.headSize)) ?? nil
        let lines = head?.split(separator: Byte.newline) ?? []
        return lines.lazy.compactMap { KeyScanner.scan(Data($0), keys: ["cwd"]).string("cwd") }.first
    }
}

/// Runs the claude command with fixed arguments, never through a shell (§ Security). The output goes to a
/// temporary file, because `claude --bg` can leave a background service that keeps a pipe open.
enum LaunchProcess {
    static let limit: TimeInterval = 30

    static func run(_ run: ClaudeRun) async -> ClaudeRunResult {
        let log = FileManager.default.temporaryDirectory.appending(path: "halo-launch-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: log.path, contents: nil),
              let output = try? FileHandle(forWritingTo: log) else {
            return ClaudeRunResult(status: -1, output: "Halo cannot write the launch log.")
        }
        defer { try? FileManager.default.removeItem(at: log) }
        let status = await exitStatus(of: process(run, output: output))
        try? output.close()
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        return ClaudeRunResult(status: status, output: text)
    }

    private static func process(_ run: ClaudeRun, output: FileHandle) -> Process {
        let process = Process()
        process.executableURL = run.binary
        process.arguments = run.arguments
        process.currentDirectoryURL = run.folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        return process
    }

    private static func exitStatus(of process: Process) async -> Int32 {
        await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                return continuation.resume(returning: -1)
            }
            let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stop)
        }
    }
}
