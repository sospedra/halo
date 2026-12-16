import Darwin
import Foundation

/// The scripted session of scripts/canary: what its two sessions must fire together.
enum CanaryPlan {
    static let expected: [CanaryExpectation] = [
        CanaryExpectation("SessionStart"),
        CanaryExpectation("UserPromptSubmit"),
        CanaryExpectation("PreToolUse", "SendMessage"),
        CanaryExpectation("PostToolUse", "SendMessage"),
        CanaryExpectation("PreToolUse", "Bash"),
        CanaryExpectation("PermissionRequest", "Bash"),
        CanaryExpectation("PostToolUse", "Bash"),
        CanaryExpectation("Stop"),
        CanaryExpectation("SessionEnd"),
    ]
}

/// "--name value" pairs of the command line.
struct CanaryOptions: Sendable {
    let values: [String: String]

    init(_ arguments: [String]) {
        let pairs = stride(from: 0, to: arguments.count - 1, by: 2).map { (arguments[$0], arguments[$0 + 1]) }
        values = Dictionary(pairs.filter { $0.0.hasPrefix("--") }.map { (String($0.0.dropFirst(2)), $0.1) }) { _, last in last }
    }

    subscript(name: String) -> String? { values[name] }

    func number(_ name: String) -> Int? { values[name].flatMap { Int($0) } }

    /// The work folder of the run: the recording, the port and the delivery result live there.
    var work: URL? { values["work"].map { URL(filePath: $0) } }
}

/// The command line scripts/canary runs. Each command prints what it found and returns its exit status.
enum CanaryTool {
    static func main(_ arguments: [String]) -> Int32 {
        let options = CanaryOptions(Array(arguments.dropFirst()))
        switch arguments.first {
        case "settings": return settings(options)
        case "record": return record(options)
        case "wait": return wait(options)
        case "deliver": return deliver(options)
        case "report": return report(options)
        case "transcripts": return transcripts(options)
        default: return fail("usage: canary-tool settings|record|wait|deliver|report|transcripts --work <folder> ...")
        }
    }

    static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("canary: \(message)\n".utf8))
        return 2
    }

    static func say(_ line: String) {
        print("canary: \(line)")
        fflush(stdout)
    }

    /// settings --port <port> --token <token>: the project's .claude/settings.json with Halo's hooks.
    static func settings(_ options: CanaryOptions) -> Int32 {
        guard let port = options.number("port").flatMap(UInt16.init(exactly:)), let token = options["token"] else {
            return fail("settings needs --port and --token")
        }
        FileHandle.standardOutput.write(CanaryHooks.settings(port: port, token: token) + Data("\n".utf8))
        return 0
    }

    /// record --work <folder>: serves hooks into <folder>/hooks.jsonl and writes the port to <folder>/port.
    static func record(_ options: CanaryOptions) -> Int32 {
        guard let work = options.work else { return fail("record needs --work") }
        do {
            let recorder = try CanaryRecorder(recording: work.appending(path: "hooks.jsonl"))
            try recorder.run(portFile: work.appending(path: "port"))
        } catch {
            return fail("the recorder cannot start: \(error)")
        }
    }

    /// wait --work <folder> --pid <pid> --event <event> --count <n> --seconds <s>: waits until the session of
    /// the claude process with that PID has sent the event n times.
    static func wait(_ options: CanaryOptions) -> Int32 {
        guard let work = options.work, let pid = options.number("pid").map(Int32.init), let event = options["event"] else {
            return fail("wait needs --work, --pid and --event")
        }
        let count = options.number("count") ?? 1
        let deadline = Date().addingTimeInterval(TimeInterval(options.number("seconds") ?? 60))
        while Date() < deadline {
            if seen(event, pid: pid, in: work) >= count { return 0 }
            usleep(200_000)
        }
        say("\(event) did not arrive \(count) times from PID \(pid) in time")
        return 1
    }

    static func seen(_ event: String, pid: Int32, in work: URL) -> Int {
        let recording = CanaryRecording(file: work.appending(path: "hooks.jsonl"))
        guard let session = recording.launch(pid: pid)?.session else { return 0 }
        return recording.count(event, session: session)
    }

    /// deliver --work <folder> --pid <pid> --text <text>: delivers one message to the inbox of the session this
    /// run started as that PID, and writes the outcome to <folder>/deliver.json.
    static func deliver(_ options: CanaryOptions) -> Int32 {
        guard let work = options.work, let pid = options.number("pid").map(Int32.init), let text = options["text"] else {
            return fail("deliver needs --work, --pid and --text")
        }
        let delivery = inbox(of: pid, in: work).map { $0.deliver(text) }
            ?? CanaryDelivery(result: "refused", detail: "no inbox socket named after PID \(pid) was reported", milliseconds: 0)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try? encoder.encode(delivery).write(to: work.appending(path: "deliver.json"))
        say("inbox delivery: \(delivery.result) after \(delivery.milliseconds) ms")
        return delivery.result == "done" ? 0 : 1
    }

    /// The inbox of the session with this PID, only when its own SessionStart hook named the socket `<pid>.sock`.
    /// The canary never connects to the socket of a session it did not start.
    static func inbox(of pid: Int32, in work: URL) -> CanaryInbox? {
        let recording = CanaryRecording(file: work.appending(path: "hooks.jsonl"))
        guard let launch = recording.launch(pid: pid), let socket = launch.query["sock"], let token = launch.query["tok"],
              URL(filePath: socket).lastPathComponent == "\(pid).sock",
              let transcript = launch.session.flatMap(recording.transcript(of:)) else { return nil }
        return CanaryInbox(socket: socket, token: token, transcript: transcript)
    }

    /// report --work <folder> --fixtures <Fixtures/0b> --sender <name> --receiver <name>: prints every difference
    /// and every failed check. Exits 0 only when nothing breaks Halo's mapping.
    static func report(_ options: CanaryOptions) -> Int32 {
        guard let work = options.work, let fixtures = options["fixtures"].map({ URL(filePath: $0) }),
              let sender = options["sender"], let receiver = options["receiver"] else {
            return fail("report needs --work, --fixtures, --sender and --receiver")
        }
        let recording = CanaryRecording(file: work.appending(path: "hooks.jsonl"))
        let baseline = CanaryFixtures.samples(in: fixtures)
        guard !baseline.isEmpty else { return fail("no fixtures in \(fixtures.path)") }
        let peer = CanaryPeerCheck(sender: sender, receiver: receiver)
        let findings = CanaryReport.findings(recording, baseline: baseline, peer: peer) + deliveryFindings(in: work)
        CanaryReport.print(findings, recording: recording, baseline: baseline)
        return findings.contains(where: \.breaks) ? 1 : 0
    }

    /// transcripts --work <folder>: the folder of each transcript the run's sessions wrote, one per line.
    static func transcripts(_ options: CanaryOptions) -> Int32 {
        guard let work = options.work else { return fail("transcripts needs --work") }
        let recording = CanaryRecording(file: work.appending(path: "hooks.jsonl"))
        let sessions = Set(recording.records.compactMap(\.session))
        let folders = Set(sessions.compactMap { recording.transcript(of: $0)?.deletingLastPathComponent().path })
        folders.sorted().forEach { print($0) }
        return 0
    }

    static func deliveryFindings(in work: URL) -> [CanaryFinding] {
        guard let delivery = delivery(in: work) else {
            return [CanaryFinding(kind: .failedCheck, subject: "inbox delivery", detail: "no delivery ran", breaks: true)]
        }
        return delivery.finding.map { [$0] } ?? []
    }

    static func delivery(in work: URL) -> CanaryDelivery? {
        (try? Data(contentsOf: work.appending(path: "deliver.json"))).flatMap { try? JSONDecoder().decode(CanaryDelivery.self, from: $0) }
    }
}

/// Every finding of one run, and how the report prints them.
enum CanaryReport {
    static func findings(_ recording: CanaryRecording, baseline: [CanarySample], peer: CanaryPeerCheck) -> [CanaryFinding] {
        let shapes = CanaryCompare(fixtures: baseline).findings(for: recording.samples, expecting: CanaryPlan.expected)
        return shapes + recording.launchFindings() + peer.findings(in: recording)
    }

    static func print(_ findings: [CanaryFinding], recording: CanaryRecording, baseline: [CanarySample]) {
        let events = Set(recording.samples.map(\.event)).sorted()
        let sessions = Set(recording.records.compactMap(\.session)).count
        CanaryTool.say("\(recording.records.count) payloads of \(events.count) events from \(sessions) sessions")
        CanaryTool.say("events: \(events.joined(separator: ", "))")
        CanaryTool.say("compared with \(baseline.count) payloads of Fixtures/0b")
        findings.forEach { CanaryTool.say($0.description) }
        let breaking = findings.filter(\.breaks).count
        CanaryTool.say("\(breaking) breaking, \(findings.count - breaking) notes")
    }
}
