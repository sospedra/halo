import Foundation

/// The status line tap of C8. Claude Code runs `halo statusline` after each assistant message and pipes one
/// JSON object to it. The tap does three things:
/// 1. It posts the JSON to the core at /t/<token>, and gives up after 50 ms.
/// 2. It runs the person's saved status line command with the same input.
/// 3. It prints that command's output unchanged. With no saved command it prints nothing.
/// The port, the token and the saved command come from Halo's config. When Halo is down, only the post fails.
enum Statusline {
    static let postLimit: TimeInterval = 0.05

    static func run(_ arguments: [String]) -> Int32 {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let config = TapConfig.read(TapConfig.file(ProcessInfo.processInfo.environment))
        return tap(input, config: config, output: .standardOutput)
    }

    /// Posts and runs at the same time, then waits for the post up to its limit.
    static func tap(_ input: Data, config: TapConfig, output: FileHandle) -> Int32 {
        let post = config.address.map { TapPost.start(input, to: $0, limit: postLimit) }
        let status = config.command.map { SavedCommand.run($0, input: input, output: output) } ?? 0
        post?.wait()
        return status
    }
}

/// What the tap reads from Halo's config file: the core's address and the saved command.
struct TapConfig: Equatable {
    var address: TapAddress?
    var command: String?

    /// ~/Library/Application Support/Halo/config.json, from HOME.
    static func file(_ environment: [String: String]) -> URL {
        let home = environment["HOME"].map { URL(filePath: $0) } ?? URL(filePath: NSHomeDirectory())
        return home.appending(path: "Library/Application Support/Halo/config.json")
    }

    static func read(_ url: URL) -> TapConfig {
        guard let data = try? Data(contentsOf: url),
              let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return TapConfig() }
        let saved = (fields["statusLine"] as? [String: Any])?["command"] as? String
        return TapConfig(address: TapAddress(fields), command: saved?.isEmpty == false ? saved : nil)
    }
}

struct TapAddress: Equatable {
    var port: UInt16
    var token: String

    init(port: UInt16, token: String) {
        self.port = port
        self.token = token
    }

    init?(_ fields: [String: Any]) {
        guard let number = fields["port"] as? NSNumber, let token = fields["token"] as? String, !token.isEmpty,
              let port = UInt16(exactly: number.intValue), port > 0 else { return nil }
        self.init(port: port, token: token)
    }

    var request: String { "POST /t/\(token) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n" }
}

/// The person's own status line command, run through the shell as Claude Code runs it.
/// It reads the same input and writes straight to the tap's output, so its bytes pass unchanged.
enum SavedCommand {
    static func run(_ command: String, input: Data, output: FileHandle) -> Int32 {
        let process = Process()
        let stdin = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardInput = stdin
        process.standardOutput = output
        guard (try? process.run()) != nil else { return 1 }
        // A command that exits before it reads its input closes the pipe. The write then fails, and that is fine.
        try? stdin.fileHandleForWriting.write(contentsOf: input)
        try? stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }
}

/// One HTTP POST over a plain socket on its own thread. Every step waits only until the deadline.
final class TapPost: @unchecked Sendable {
    private let finished = DispatchSemaphore(value: 0)
    private let deadline: DispatchTime

    private init(deadline: DispatchTime) {
        self.deadline = deadline
    }

    static func start(_ body: Data, to address: TapAddress, limit: TimeInterval) -> TapPost {
        let post = TapPost(deadline: .now() + limit)
        let message = Data((address.request + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n").utf8) + body
        let thread = Thread {
            TapSocket(port: address.port, deadline: post.deadline)?.send(message)
            post.finished.signal()
        }
        thread.start()
        return post
    }

    /// Returns when the post ends, or at the deadline.
    func wait() {
        _ = finished.wait(timeout: deadline)
    }
}

/// A non-blocking TCP socket to 127.0.0.1. It never raises SIGPIPE.
struct TapSocket {
    let handle: Int32
    let deadline: DispatchTime

    init?(port: UInt16, deadline: DispatchTime) {
        let handle = socket(AF_INET, SOCK_STREAM, 0)
        guard handle >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(handle, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(handle, F_SETFL, fcntl(handle, F_GETFL) | O_NONBLOCK)
        self.handle = handle
        self.deadline = deadline
        guard connect(port) else {
            close(handle)
            return nil
        }
    }

    private func connect(_ port: UInt16) -> Bool {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard result != 0 else { return true }
        return errno == EINPROGRESS && ready(Int16(POLLOUT)) && pendingError() == 0
    }

    /// Writes the whole message, then waits for the first bytes of the answer, and closes.
    func send(_ message: Data) {
        defer { close(handle) }
        var sent = 0
        while sent < message.count, ready(Int16(POLLOUT)) {
            let count = message.withUnsafeBytes { write(handle, $0.baseAddress! + sent, message.count - sent) }
            guard count > 0 else { return }
            sent += count
        }
        guard sent == message.count, ready(Int16(POLLIN)) else { return }
        var answer = [UInt8](repeating: 0, count: 64)
        _ = read(handle, &answer, answer.count)
    }

    private func ready(_ events: Int16) -> Bool {
        let now = DispatchTime.now().uptimeNanoseconds
        guard deadline.uptimeNanoseconds > now else { return false }
        let wait = Int32((deadline.uptimeNanoseconds - now) / 1_000_000) + 1
        var target = pollfd(fd: handle, events: events, revents: 0)
        return poll(&target, 1, wait) > 0 && target.revents & events != 0
    }

    private func pendingError() -> Int32 {
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(handle, SOL_SOCKET, SO_ERROR, &error, &length)
        return error
    }
}
