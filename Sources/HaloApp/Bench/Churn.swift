#if HALO_BENCH
import Foundation

/// The load of the busy-day probes, as one helper process hands it to the core: `count` live sessions that
/// start short processes and send their hooks for `seconds`. The helper is this binary, run as the `churn` probe,
/// so the CPU of the probe that measures holds the core alone, and no fork, pipe or hook client.
struct ChurnPlan: Codable {
    var sessions: Int
    var seconds: Int
    var startsPerSecond: Int
    /// A hook after every this many process starts.
    var hookEvery: Int
    var port: UInt16
    var token: String
    /// The made-up home folder: the script that stands in for claude, and where session and socket files go.
    var script: String
    var sessionsFolder: String
    var socketFolder: String

    static let variable = "HALO_CHURN_PLAN"
    var starts: Int { seconds * startsPerSecond }
}

/// The made-up live sessions of the busy-day probes. Each one is a small shell that stands in for the claude
/// process of a session: its session file and its inbox socket file carry its PID, as Claude Code writes them.
/// A line on the shell's input makes it start one short process, as a hook command or a status line run does.
final class ChurnSessions {
    struct Live {
        let payloads: HookPayloads
        let shell: Process
        let input: FileHandle
    }

    static let projects = ["lantern", "harbor", "meadow", "quarry", "orchard", "ember", "tundra", "willow"]
    /// The short process lives 100 ms, as a hook command does.
    static let script = "while read -r line; do /bin/sleep 0.1; done\n"

    let plan: ChurnPlan
    let live: [Live]

    init(_ plan: ChurnPlan) throws {
        let script = URL(filePath: plan.script)
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: URL(filePath: plan.socketFolder), withIntermediateDirectories: true)
        try Data(Self.script.utf8).write(to: script)
        self.plan = plan
        live = try (0..<plan.sessions).map { try Self.launch($0, plan) }
    }

    private static func launch(_ index: Int, _ plan: ChurnPlan) throws -> Live {
        let session = String(format: "c0ffee00-0000-4000-8000-%012d", index)
        let folder = "/Users/dev/code/\(projects[index % projects.count])"
        let input = Pipe()
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = [plan.script]
        shell.standardInput = input
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
        let pid = shell.processIdentifier
        let record: [String: Any] = ["pid": Int(pid), "sessionId": session, "cwd": folder]
        try JSONSerialization.data(withJSONObject: record).write(to: URL(filePath: plan.sessionsFolder).appending(path: "\(pid).json"))
        try Data().write(to: URL(filePath: plan.socketFolder).appending(path: "\(pid).sock"))
        return Live(payloads: HookPayloads(session: session, folder: folder), shell: shell, input: input.fileHandleForWriting)
    }

    /// The SessionStart hook of every session, through the command route, with its PID and its socket.
    func announce(with client: HookClient) throws {
        for session in live {
            let pid = session.shell.processIdentifier
            let socket = URL(filePath: plan.socketFolder).appending(path: "\(pid).sock").path
            _ = try client.post(session.payloads.sessionStart(), route: "s", query: "?pid=\(pid)&sock=\(socket)&tok=bench")
        }
    }

    /// One short process under the session's shell.
    func startProcess(in index: Int) {
        try? live[index % live.count].input.write(contentsOf: Data("go\n".utf8))
    }

    /// The session's next tool call starts, or the one before it ends.
    func hook(_ count: Int, with client: HookClient) throws {
        let session = live[count % live.count].payloads
        let call = count / live.count
        _ = try client.post(call % 2 == 0 ? session.preToolUse(call / 2) : session.postToolUse(call / 2))
    }

    func stop() {
        for session in live {
            try? session.input.close()
            session.shell.terminate()
        }
    }
}

/// The `churn` probe: the helper process. It brings the sessions up and says `ready`. On each `go` it runs
/// the load of its plan and says `done`. It stops the sessions when its input closes.
@MainActor enum ChurnHelper {
    static func run(_ context: BenchProbe.Context) async throws -> [BenchProbe.Result] {
        let file = URL(filePath: ProcessInfo.processInfo.environment[ChurnPlan.variable] ?? "")
        let plan = try JSONDecoder().decode(ChurnPlan.self, from: Data(contentsOf: file))
        let sessions = try ChurnSessions(plan)
        defer { sessions.stop() }
        let client = HookClient(port: plan.port, token: plan.token)
        try sessions.announce(with: client)
        say("ready")
        for try await line in FileHandle.standardInput.bytes.lines where line == "go" {
            try await load(sessions, client)
            say("done")
        }
        return []
    }

    /// A short process every beat and a hook every few beats, each from the next session.
    private static func load(_ sessions: ChurnSessions, _ client: HookClient) async throws {
        let plan = sessions.plan
        let beat = Duration.seconds(1) / plan.startsPerSecond
        let start = ContinuousClock.now
        for count in 0..<plan.starts {
            sessions.startProcess(in: count)
            if count % plan.hookEvery == 0 { try sessions.hook(count / plan.hookEvery, with: client) }
            try await Task.sleep(until: start + beat * (count + 1), clock: .continuous)
        }
    }

    private static func say(_ word: String) {
        FileHandle.standardOutput.write(Data("\(word)\n".utf8))
    }
}

/// The helper process, as the measuring probe drives it.
@MainActor final class ChurnSource {
    enum Failure: Error { case helperEnded }

    private let helper = Process()
    private let input = Pipe()
    private var lines: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator

    /// Starts the helper on the plan and waits until its sessions are up.
    init(_ plan: ChurnPlan, in folder: URL) async throws {
        let file = folder.appending(path: "churn.json")
        try JSONEncoder().encode(plan).write(to: file)
        let output = Pipe()
        helper.executableURL = Bundle.main.executableURL
        helper.arguments = ["--bench", "churn", "--work", folder.appending(path: "helper").path]
        helper.environment = ProcessInfo.processInfo.environment.merging([ChurnPlan.variable: file.path]) { $1 }
        helper.standardInput = input
        helper.standardOutput = output
        lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
        try helper.run()
        try await wait(for: "ready")
    }

    /// Runs the load of the plan once, from start to end.
    func load() async throws {
        try input.fileHandleForWriting.write(contentsOf: Data("go\n".utf8))
        try await wait(for: "done")
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        helper.waitUntilExit()
    }

    private func wait(for word: String) async throws {
        var reader = lines
        defer { lines = reader }
        while let line = try await reader.next() {
            if line == word { return }
        }
        throw Failure.helperEnded
    }
}
#endif
