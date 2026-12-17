#if HALO_BENCH
import Foundation

/// The made-up live sessions of the busy-day probes. Each one is a small shell that stands in for the claude
/// process of a session: its session file and its inbox socket file carry its PID, as Claude Code writes them.
/// A line on the shell's input makes it start one short process, as a hook command or a status line run does.
/// The shells do the starting, so the probe's own CPU holds no fork.
final class ChurnSessions {
    struct Live {
        let payloads: HookPayloads
        let shell: Process
        let input: FileHandle
    }

    static let projects = ["lantern", "harbor", "meadow", "quarry", "orchard", "ember", "tundra", "willow"]
    /// The short process lives 100 ms, as a hook command does.
    static let script = "while read -r line; do /bin/sleep 0.1; done\n"

    let live: [Live]

    init(home: BenchHome, count: Int) throws {
        let script = home.paths.binaries[0]
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.paths.socketFolders[0], withIntermediateDirectories: true)
        try Data(Self.script.utf8).write(to: script)
        live = try (0..<count).map { try Self.launch($0, script: script, home: home) }
    }

    private static func launch(_ index: Int, script: URL, home: BenchHome) throws -> Live {
        let session = String(format: "c0ffee00-0000-4000-8000-%012d", index)
        let folder = "/Users/dev/code/\(projects[index % projects.count])"
        let input = Pipe()
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = [script.path]
        shell.standardInput = input
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
        let pid = shell.processIdentifier
        let record: [String: Any] = ["pid": Int(pid), "sessionId": session, "cwd": folder]
        try JSONSerialization.data(withJSONObject: record).write(to: home.paths.sessionsFolder.appending(path: "\(pid).json"))
        try Data().write(to: home.paths.socketFolders[0].appending(path: "\(pid).sock"))
        return Live(payloads: HookPayloads(session: session, folder: folder), shell: shell, input: input.fileHandleForWriting)
    }

    /// The SessionStart hook of every session, through the command route, with its PID and its socket.
    func announce(with client: HookClient, home: BenchHome) throws {
        for session in live {
            let pid = session.shell.processIdentifier
            let socket = home.paths.socketFolders[0].appending(path: "\(pid).sock").path
            _ = try client.post(session.payloads.sessionStart(), route: "s", query: "?pid=\(pid)&sock=\(socket)&tok=bench")
        }
    }

    /// One short process under the session's shell.
    func startProcess(in index: Int) {
        try? live[index % live.count].input.write(contentsOf: Data("go\n".utf8))
    }

    func stop() {
        for session in live {
            try? session.input.close()
            session.shell.terminate()
        }
    }
}
#endif
