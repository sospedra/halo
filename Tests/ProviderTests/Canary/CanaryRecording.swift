import Foundation

/// One request the recorder took: the door it came through, its query, and its payload.
/// `route` is "http" for `/h/<token>`, "command" for `/s/<token>`, the SessionStart command hook.
struct CanaryRecord: Sendable {
    let route: String
    let query: [String: String]
    let payload: CanaryJSON

    init?(line: Data) {
        guard let object = CanaryJSON.parse(line), let route = object["route"]?.string, let payload = object["payload"] else {
            return nil
        }
        self.route = route
        self.payload = payload
        let fields: [String: CanaryJSON] = if case .object(let fields) = object["query"] { fields } else { [:] }
        query = fields.compactMapValues(\.string)
    }

    var event: String? { payload["hook_event_name"]?.string }
    var session: String? { payload["session_id"]?.string }
}

/// The hooks one canary run recorded, in arrival order (hooks.jsonl in the work folder).
struct CanaryRecording: Sendable {
    let records: [CanaryRecord]

    init(records: [CanaryRecord]) {
        self.records = records
    }

    init(file: URL) {
        records = CanaryLines.read(file).compactMap(CanaryRecord.init(line:))
    }

    var samples: [CanarySample] {
        records.compactMap { CanarySample($0.payload) }
    }

    /// The SessionStart command hook of the claude process with this PID.
    func launch(pid: Int32) -> CanaryRecord? {
        records.first { $0.route == "command" && $0.query["pid"] == String(pid) }
    }

    /// The session a name was given to with `--name`. The name rides in `session_title`.
    func session(named name: String) -> String? {
        records.first { $0.payload["session_title"]?.string == name }?.session
    }

    func count(_ event: String, session: String) -> Int {
        records.filter { $0.event == event && $0.session == session }.count
    }

    func transcript(of session: String) -> URL? {
        records.lazy.filter { $0.session == session }.compactMap { $0.payload["transcript_path"]?.string }.first
            .map { URL(filePath: $0) }
    }

    /// Decisions 9.1, 9.6 and 9.20: every SessionStart command hook reports the PID, the inbox socket and the
    /// inbox token, and the socket file is named after the PID.
    func launchFindings() -> [CanaryFinding] {
        records.filter { $0.route == "command" }.flatMap(Self.launchFindings)
    }

    private static let launchKeys = [("pid", "the PID ($PPID)"), ("sock", "the inbox socket"), ("tok", "the inbox token")]

    private static func launchFindings(_ record: CanaryRecord) -> [CanaryFinding] {
        let subject = "SessionStart command hook"
        let empty = launchKeys.filter { record.query[$0.0, default: ""].isEmpty }.map { _, name in
            CanaryFinding(kind: .failedCheck, subject: subject, detail: "reports no \(name)", breaks: true)
        }
        guard empty.isEmpty, let pid = record.query["pid"], let socket = record.query["sock"] else { return empty }
        guard URL(filePath: socket).lastPathComponent != "\(pid).sock" else { return [] }
        return [CanaryFinding(kind: .failedCheck, subject: subject, detail: "the inbox socket is not named <pid>.sock", breaks: true)]
    }
}

/// The recorded payloads of `Fixtures/0b/`: one file per hook in `hooks/`, and the busy day.
enum CanaryFixtures {
    static func samples(in folder: URL) -> [CanarySample] {
        hookFiles(in: folder.appending(path: "hooks")) + busyDay(folder.appending(path: "busy-day-hooks.jsonl"))
    }

    static func hookFiles(in folder: URL) -> [CanarySample] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap(CanaryJSON.parse).flatMap(CanarySample.init)
        }
    }

    static func busyDay(_ file: URL) -> [CanarySample] {
        CanaryLines.read(file).compactMap { CanaryJSON.parse($0)?["payload"] }.compactMap(CanarySample.init)
    }
}

/// The lines of a JSON Lines file.
enum CanaryLines {
    static func read(_ file: URL) -> [Data] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return split(data)
    }

    static func split(_ data: Data) -> [Data] {
        data.split(separator: UInt8(ascii: "\n")).map { Data($0) }
    }
}

/// C3 through the inbox: the sender's SendMessage reaches the receiver's transcript as a peer user line that
/// names the sender by its socket and its name, which Halo reads to draw the message line.
struct CanaryPeerCheck: Sendable {
    let sender: String
    let receiver: String

    static let subject = "SendMessage between the sessions"

    func findings(in recording: CanaryRecording) -> [CanaryFinding] {
        guard let from = recording.session(named: sender), let to = recording.session(named: receiver),
              let transcript = recording.transcript(of: to) else {
            return [failure("the recording does not name both sessions")]
        }
        guard let sent = sentMessage(from, in: recording) else { return [failure("the sender's SendMessage has no result")] }
        let lines = CanaryLines.read(transcript).compactMap(CanaryJSON.parse)
        guard let origin = lines.lazy.compactMap({ Self.peerOrigin($0) }).first(where: sent.matches) else {
            return [failure("the receiver's transcript has no peer line for it")]
        }
        return senderFindings(origin)
    }

    /// Halo finds the sender by the socket in `from`, else by `name`. Losing both loses the message line's sender.
    func senderFindings(_ origin: CanaryJSON) -> [CanaryFinding] {
        let socket = origin["from"]?.string?.hasPrefix("uds:") == true
        let named = origin["name"]?.string == sender
        switch (socket, named) {
        case (true, true): return []
        case (false, false): return [failure("the peer line names its sender by neither socket nor name")]
        case (false, true): return [note("the peer line has no uds: socket in origin.from")]
        case (true, false): return [note("the peer line has no sender name in origin.name")]
        }
    }

    struct Sent {
        let id: String?
        let text: String

        func matches(_ origin: CanaryJSON) -> Bool {
            if let id, let theirs = origin["msg_id"]?.string { return id == theirs }
            return origin["body"]?.string?.contains(text) == true
        }
    }

    func sentMessage(_ session: String, in recording: CanaryRecording) -> Sent? {
        let post = recording.records.first { record in
            record.session == session && record.event == "PostToolUse" && record.payload["tool_name"]?.string == "SendMessage"
        }
        guard let payload = post?.payload, payload["tool_response"] != nil else { return nil }
        return Sent(id: payload["tool_response"]?["msg_id"]?.string, text: payload["tool_input"]?["message"]?.string ?? "")
    }

    static func peerOrigin(_ line: CanaryJSON) -> CanaryJSON? {
        guard line["type"]?.string == "user", let origin = line["origin"], origin["kind"]?.string == "peer" else { return nil }
        return origin
    }

    private func failure(_ detail: String) -> CanaryFinding {
        CanaryFinding(kind: .failedCheck, subject: Self.subject, detail: detail, breaks: true)
    }

    private func note(_ detail: String) -> CanaryFinding {
        CanaryFinding(kind: .failedCheck, subject: Self.subject, detail: detail, breaks: false)
    }
}
