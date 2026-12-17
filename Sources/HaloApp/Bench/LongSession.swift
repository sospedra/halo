#if HALO_BENCH
import Foundation

/// A long made-up session in the line shapes Claude Code writes: a prompt, then many steps of thinking,
/// a tool call and its large result, then a Markdown reply. Every word comes from the lists below.
struct LongSession {
    struct Shape {
        var bytes = 0
        var lines = 0
        var turns = 0
    }

    let session: String
    var megabytes = 40
    var folder = "/Users/dev/code/lantern"

    private static let words = [
        "lantern", "gauge", "ring", "panel", "ledger", "harbor", "meridian", "socket", "buffer", "window", "signal",
        "cursor", "margin", "shader", "layout", "anchor", "packet", "render", "column", "border", "module", "thread",
    ]
    private static let files = [
        "Sources/LanternKit/Gauges/Rendering/RingGaugeRenderer+Accessibility.swift",
        "Sources/LanternApp/Windows/Inspector/Panels/Summary/SummaryStripLayoutEngine.swift",
        "Tests/LanternKitTests/Gauges/Rendering/RingGaugeRendererSnapshotTests.swift",
        "docs/architecture/decisions/0042-move-the-ledger-writer-off-the-main-thread.md",
    ]

    /// Writes turns until the file holds `megabytes`. Returns what it wrote.
    func write(to file: URL) throws -> Shape {
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var shape = Shape()
        var dice = Dice(seed: 20_261_217)
        while shape.bytes < megabytes * 1_048_576 {
            let lines = turn(shape.turns, &dice)
            let data = try lines.reduce(into: Data()) { $0 += try JSONSerialization.data(withJSONObject: $1) + Data([0x0A]) }
            try handle.write(contentsOf: data)
            shape.bytes += data.count
            shape.lines += lines.count
            shape.turns += 1
        }
        return shape
    }

    // MARK: - One turn

    private func turn(_ index: Int, _ dice: inout Dice) -> [[String: Any]] {
        var clock = Stamp(turn: index)
        let prompt = line("user", ["role": "user", "content": Self.sentences(1 + dice.roll(3), &dice)], &clock)
        let steps = (0..<(8 + dice.roll(9))).flatMap { step($0, &clock, &dice) }
        let reply = line("assistant", Self.message([["type": "text", "text": Self.reply(index, &dice)]]), &clock)
        let queue: [String: Any] = ["type": "queue-operation", "operation": "dequeue", "sessionId": session, "timestamp": clock.text]
        return [queue, prompt] + steps + [reply]
    }

    private func step(_ index: Int, _ clock: inout Stamp, _ dice: inout Dice) -> [[String: Any]] {
        let id = "toolu_\(clock.turn)_\(index)"
        let call = Self.call(index, &dice)
        let output = Self.output(2_000 + dice.roll(38_000), &dice)
        var thinking = line("assistant", Self.message([["type": "thinking", "thinking": "", "signature": Self.signature(&dice)]]), &clock)
        thinking["thinkingDurationMs"] = 200 + dice.roll(4_000)
        let said = line("assistant", Self.message([["type": "text", "text": Self.sentences(1, &dice)]]), &clock)
        let use = line("assistant", Self.message([["type": "tool_use", "id": id, "name": call.name, "input": call.input]]), &clock)
        var result = line("user", ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": output]]], &clock)
        result["toolUseResult"] = ["stdout": output, "stderr": "", "interrupted": false]
        return [thinking] + (index % 3 == 0 ? [said] : []) + [use, result]
    }

    private func line(_ type: String, _ message: [String: Any], _ clock: inout Stamp) -> [String: Any] {
        clock.tick()
        return [
            "parentUuid": clock.parent, "isSidechain": false, "type": type, "uuid": clock.uuid, "timestamp": clock.text,
            "sessionId": session, "cwd": folder, "version": "2.1.348", "gitBranch": "main", "userType": "external",
            "message": message.merging(type == "assistant" ? ["id": "msg_" + clock.uuid] : [:]) { first, _ in first },
        ]
    }

    private static func message(_ content: [[String: Any]]) -> [String: Any] {
        let usage = ["input_tokens": 3, "output_tokens": 120, "cache_read_input_tokens": 14_000, "cache_creation_input_tokens": 0]
        return ["type": "message", "role": "assistant", "model": "claude-haiku-5-5", "content": content, "usage": usage]
    }

    // MARK: - Made-up text

    private static func call(_ index: Int, _ dice: inout Dice) -> (name: String, input: [String: Any]) {
        let file = "/Users/dev/code/lantern/" + files[dice.roll(files.count)]
        switch index % 4 {
        case 0: return ("Read", ["file_path": file])
        case 1:
            let command = "cd /Users/dev/code/lantern && swift build --product LanternApp 2>&1 | grep -E 'error|warning' | sort | uniq -c | head -40"
            return ("Bash", ["command": command, "description": "Build the app and count the problems"])
        case 2: return ("Edit", ["file_path": file, "old_string": sentences(1, &dice), "new_string": sentences(1, &dice)])
        default: return ("Grep", ["pattern": words[dice.roll(words.count)], "path": "/Users/dev/code/lantern/Sources"])
        }
    }

    private static func sentences(_ count: Int, _ dice: inout Dice) -> String {
        (0..<count).map { _ in
            let picked = (0..<(8 + dice.roll(14))).map { _ in words[dice.roll(words.count)] }
            return "The " + picked.joined(separator: " ") + "."
        }.joined(separator: " ")
    }

    private static func output(_ size: Int, _ dice: inout Dice) -> String {
        var text = ""
        var number = 1
        while text.utf8.count < size {
            text += "\(number)\t    let \(words[dice.roll(words.count)]) = \(words[dice.roll(words.count)]).\(words[dice.roll(words.count)])(\(dice.roll(900)))\n"
            number += 1
        }
        return text
    }

    private static func signature(_ dice: inout Dice) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
        return String((0..<1_400).map { _ in alphabet[dice.roll(alphabet.count)] })
    }

    /// A reply as an agent writes one: a heading, paragraphs, a list, a code block and a table.
    private static func reply(_ index: Int, _ dice: inout Dice) -> String {
        let bullets = (0..<(3 + dice.roll(4))).map { _ in "- `\(files[dice.roll(files.count)])`: " + sentences(1, &dice) }
        let code = (0..<(6 + dice.roll(10))).map { _ in "    let \(words[dice.roll(words.count)]) = \(words[dice.roll(words.count)])(\(dice.roll(90)))" }
        let rows = (0..<4).map { _ in "| \(words[dice.roll(words.count)]) | \(dice.roll(400)) ms | \(dice.roll(400)) ms |" }
        return [
            "## Step \(index): what changed", sentences(3, &dice), bullets.joined(separator: "\n"),
            "```swift\nfunc render() {\n" + code.joined(separator: "\n") + "\n}\n```",
            "| Part | Before | After |\n| --- | --- | --- |\n" + rows.joined(separator: "\n"),
            "**Next:** " + sentences(2, &dice),
        ].joined(separator: "\n\n")
    }
}

/// The same numbers on every run, so every run writes the same session.
private struct Dice {
    var seed: UInt64

    mutating func roll(_ sides: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(sides))
    }
}

/// The id and the time of each line of a turn. A turn takes a minute, a line a part of a second.
private struct Stamp {
    let turn: Int
    private var count = 0

    init(turn: Int) {
        self.turn = turn
    }

    var uuid: String { String(format: "%08x-0000-4000-8000-%012x", turn, count) }
    var parent: Any { count > 1 ? String(format: "%08x-0000-4000-8000-%012x", turn, count - 1) : NSNull() }

    var text: String {
        let at = Date(timeIntervalSince1970: 1_797_292_800 + Double(turn) * 60 + Double(count) * 0.05)
        return at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    mutating func tick() {
        count += 1
    }
}
#endif
