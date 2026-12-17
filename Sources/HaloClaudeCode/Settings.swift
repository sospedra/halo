import Foundation
import HaloKit

/// Halo's hook entries in ~/.claude/settings.json (§ Setup steps, with decision 9.1).
enum HookEntries {
    static let stepID = "hooks"

    /// Every event that gets the HTTP entry with a 2 s timeout. SessionStart gets only the command entry.
    static let httpEvents = [
        "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionDenied",
        "Notification", "Stop", "StopFailure", "Interrupt", "SubagentStart", "SubagentStop", "TeammateIdle",
        "TaskCreated", "TaskCompleted", "PreCompact", "PostCompact", "CwdChanged",
    ]

    static func url(port: UInt16, token: String) -> String {
        "http://127.0.0.1:\(port)/h/\(token)"
    }

    static func command(port: UInt16, token: String) -> String {
        "curl -s -m 1 --data-binary @- \"http://127.0.0.1:\(port)/s/\(token)"
            + "?pid=$PPID&sock=$CLAUDE_CODE_MESSAGING_SOCKET&tok=$CLAUDE_CODE_MESSAGING_TOKEN\" || true"
    }

    static func http(port: UInt16, token: String, timeout: Double) -> JSONValue {
        .object(["type": .string("http"), "url": .string(url(port: port, token: token)), "timeout": .number(timeout)])
    }

    /// The hooks block, one matcher group per event. No entry sets onFailure, so a failed hook lets Claude Code go on.
    static func block(port: UInt16, token: String) -> [String: JSONValue] {
        let group = { (entry: JSONValue) in JSONValue.array([.object(["hooks": .array([entry])])]) }
        var block = Dictionary(uniqueKeysWithValues: httpEvents.map { ($0, group(http(port: port, token: token, timeout: 2))) })
        block["PermissionRequest"] = group(http(port: port, token: token, timeout: 600))
        let start = JSONValue.object([
            "type": .string("command"), "async": .bool(true), "command": .string(command(port: port, token: token)),
        ])
        block["SessionStart"] = group(start)
        return block
    }

    /// An entry is Halo's when its URL or command carries Halo's token.
    static func isHalo(_ entry: JSONValue, token: String) -> Bool {
        let target = entry.text("url") ?? entry.text("command") ?? ""
        return target.contains("/h/\(token)") || target.contains("/s/\(token)")
    }

    /// The settings with Halo's entries removed, and nothing else changed.
    static func removed(from settings: JSONValue, token: String) -> JSONValue {
        guard var fields = settings.object, let hooks = fields["hooks"]?.object else { return settings }
        let kept = hooks.compactMapValues { groups in strip(groups, token: token) }
        fields["hooks"] = kept.isEmpty ? nil : .object(kept)
        return .object(fields)
    }

    private static func strip(_ groups: JSONValue, token: String) -> JSONValue? {
        guard let list = groups.array else { return groups }
        let kept = list.compactMap { group -> JSONValue? in
            guard var fields = group.object, let entries = fields["hooks"]?.array else { return group }
            let others = entries.filter { !isHalo($0, token: token) }
            guard !others.isEmpty else { return nil }
            fields["hooks"] = .array(others)
            return .object(fields)
        }
        return kept.isEmpty ? nil : .array(kept)
    }

    /// The settings with Halo's entries for this port, after any older Halo entries.
    static func merged(into settings: JSONValue, port: UInt16, token: String) -> JSONValue {
        var fields = removed(from: settings, token: token).object ?? [:]
        var hooks = fields["hooks"]?.object ?? [:]
        for (event, groups) in block(port: port, token: token) {
            hooks[event] = .array((hooks[event]?.array ?? []) + (groups.array ?? []))
        }
        fields["hooks"] = .object(hooks)
        return .object(fields)
    }

    /// True when every entry of the block is in the settings, with this port.
    static func installed(in settings: JSONValue, port: UInt16, token: String) -> Bool {
        block(port: port, token: token).allSatisfy { event, groups in
            let wanted = groups.array?.first?["hooks"]?.array?.first
            let present = settings["hooks"]?[event]?.array?.flatMap { $0["hooks"]?.array ?? [] } ?? []
            return wanted.map(present.contains) ?? false
        }
    }

    static func step(port: UInt16, token: String) -> SetupStep {
        let change = JSONValue.object(["hooks": .object(block(port: port, token: token))])
        return SetupStep(
            id: stepID, title: "Claude Code hooks",
            change: "Add to ~/.claude/settings.json:\n" + SettingsFile.text(change)
        )
    }
}

/// Reads and writes ~/.claude/settings.json and Halo's config.json.
///
/// 1. `read` is for readers only. A missing or broken file reads as an empty object.
/// 2. Every write goes through `save`. It writes only over a file it read back as plain JSON, with every key and
///    value, and only when the file still holds the bytes it read. A read-only file is refused.
/// 3. The write goes to the file a link points to, so the link stays. The file keeps its mode and its byte order mark.
/// 4. The new text goes to a temporary file in the same folder, which then replaces the file in one rename.
enum SettingsFile {
    /// A settings file as Halo read it: the file itself, its bytes (nil when it does not exist) and its fields.
    struct Loaded {
        let url: URL
        let name: String
        let bytes: Data?
        let value: JSONValue
    }

    static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])

    static func read(_ url: URL) -> JSONValue {
        guard let data = try? Data(contentsOf: url), let value = JSONValue.parse(data), value.object != nil else {
            return .object([:])
        }
        return value
    }

    static func text(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// The fields of a file Halo may write over. A missing file has none. Throws a `SettingsRefusal` otherwise.
    static func fields(_ url: URL) throws -> [String: JSONValue] {
        try load(url).value.object ?? [:]
    }

    /// The one safe change: reads the file, lets `change` edit its fields, and saves them when they changed.
    static func edit(_ url: URL, mode: Int? = nil, _ change: (inout [String: JSONValue]) throws -> Void) throws {
        let file = try load(url)
        try writable(file)
        var fields = file.value.object ?? [:]
        try change(&fields)
        guard JSONValue.object(fields) != file.value else { return }
        try save(.object(fields), over: file, mode: mode)
    }

    /// Writes a value built from `read`. The file must still be one Halo can write over.
    static func write(_ value: JSONValue, to url: URL) throws {
        try save(value, over: load(url), mode: nil)
    }

    static func load(_ link: URL) throws -> Loaded {
        let url = try target(of: link)
        let name = shown(link)
        guard let bytes = try contents(of: url, name) else { return Loaded(url: url, name: name, bytes: nil, value: .object([:])) }
        do {
            try PlainJSON.check(bytes)
        } catch {
            throw SettingsRefusal.notPlainJSON(name, flaw: error.text)
        }
        guard let value = JSONValue.parse(bytes) else { throw SettingsRefusal.notPlainJSON(name, flaw: "it is not valid JSON text") }
        guard value.object != nil else { throw SettingsRefusal.notAnObject(name) }
        return Loaded(url: url, name: name, bytes: bytes, value: value)
    }

    /// The file a link points to, through every link on the way. A path that is no link is its own file.
    static func target(of link: URL) throws -> URL {
        var url = link
        for _ in 0..<32 {
            guard let next = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return url }
            url = URL(filePath: next, relativeTo: url.deletingLastPathComponent()).absoluteURL.standardizedFileURL
        }
        throw SettingsRefusal.notAFile(shown(link))
    }

    /// The bytes of the file, or nil when it does not exist.
    static func contents(of url: URL, _ name: String) throws -> Data? {
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) else { return nil }
        guard !folder.boolValue else { throw SettingsRefusal.notAFile(name) }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw SettingsRefusal.unreadable(name, reason: error.localizedDescription)
        }
    }

    static func writable(_ file: Loaded) throws {
        guard file.bytes == nil || FileManager.default.isWritableFile(atPath: file.url.path) else {
            throw SettingsRefusal.readOnly(file.name)
        }
    }

    /// The one place that writes a settings or config file. `mode` replaces the file's own mode.
    static func save(_ value: JSONValue, over file: Loaded, mode: Int?) throws {
        try writable(file)
        guard (try? contents(of: file.url, file.name)) == file.bytes else { throw SettingsRefusal.changed(file.name) }
        let mark = file.bytes?.starts(with: byteOrderMark) == true ? byteOrderMark : Data()
        let data = mark + Data((text(value) + "\n").utf8)
        let kept = (try? FileManager.default.attributesOfItem(atPath: file.url.path))?[.posixPermissions] as? Int
        do {
            try replace(file.url, with: data, mode: mode ?? kept ?? 0o644)
        } catch {
            throw SettingsRefusal.unwritable(file.name, reason: error.localizedDescription)
        }
    }

    /// Writes a temporary file beside `url`, open only to its owner until it takes `mode`, then renames it over `url`.
    static func replace(_ url: URL, with data: Data, mode: Int) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appending(path: ".\(url.lastPathComponent).halo-\(UUID().uuidString)")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { unlink(temporary.path) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        guard fchmod(descriptor, mode_t(mode)) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try handle.synchronize()
        try handle.close()
        guard rename(temporary.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// The path as the person reads it, with ~ for the home folder.
    static func shown(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}

/// Why Halo wrote nothing to a settings file. The setup step shows the one line with Retry.
enum SettingsRefusal: Error, Equatable, LocalizedError {
    case notPlainJSON(String, flaw: String)
    case notAnObject(String)
    case notAFile(String)
    case readOnly(String)
    case changed(String)
    case unreadable(String, reason: String)
    case unwritable(String, reason: String)

    var errorDescription: String? {
        switch self {
        case let .notPlainJSON(file, flaw): "Halo changed nothing in \(file): \(flaw). Correct the file, then Retry."
        case let .notAnObject(file): "Halo changed nothing in \(file): it does not hold one JSON object. Correct the file, then Retry."
        case let .notAFile(file): "Halo changed nothing in \(file): it is not a file. Correct it, then Retry."
        case let .readOnly(file): "Halo changed nothing in \(file): the file is read-only. Make it writable, then Retry."
        case let .changed(file): "Halo changed nothing in \(file): another program changed it at the same moment. Retry."
        case let .unreadable(file, reason): "Halo could not read \(file): \(Self.line(reason))"
        case let .unwritable(file, reason): "Halo could not write \(file): \(Self.line(reason))"
        }
    }

    private static func line(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    }
}

/// A strict reader of one JSON document (RFC 8259). It checks and keeps nothing. What it accepts, `JSONValue.parse`
/// reads, and Halo writes back with every key and value. Foundation's readers also take trailing commas and
/// repeated keys, so Halo checks first. A leading byte order mark is allowed.
struct PlainJSON {
    struct Flaw: Error {
        let text: String
    }

    private let bytes: [UInt8]
    private var index = 0

    static func check(_ data: Data) throws(Flaw) {
        let body = data.starts(with: SettingsFile.byteOrderMark) ? data.dropFirst(3) : data[...]
        var reader = PlainJSON(bytes: Array(body))
        try reader.value()
        reader.skipBlanks()
        guard reader.index == reader.bytes.count else { throw reader.flaw("has text after the end of the JSON") }
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private mutating func value() throws(Flaw) {
        switch try next() {
        case UInt8(ascii: "{"): try object()
        case UInt8(ascii: "["): try array()
        case UInt8(ascii: "\""): _ = try string()
        case UInt8(ascii: "t"): try word("true")
        case UInt8(ascii: "f"): try word("false")
        case UInt8(ascii: "n"): try word("null")
        default: try number()
        }
    }

    private mutating func object() throws(Flaw) {
        index += 1
        var keys: Set<String> = []
        guard try !closes("}") else { return }
        repeat {
            guard try next() == UInt8(ascii: "\"") else { throw flaw("has a key that is not in double quotes") }
            let key = try string()
            guard keys.insert(key).inserted else { throw flaw("repeats the key \"\(key)\"") }
            guard try next() == UInt8(ascii: ":") else { throw flaw("has no colon after a key") }
            index += 1
            try value()
        } while try separates("}")
    }

    private mutating func array() throws(Flaw) {
        index += 1
        guard try !closes("]") else { return }
        repeat { try value() } while try separates("]")
    }

    /// True, past the bracket, when the next byte closes an empty object or array.
    private mutating func closes(_ bracket: Unicode.Scalar) throws(Flaw) -> Bool {
        guard try next() == UInt8(ascii: bracket) else { return false }
        index += 1
        return true
    }

    /// After a member: true past a comma, false past the closing bracket. A comma right before the bracket is a flaw.
    private mutating func separates(_ bracket: Unicode.Scalar) throws(Flaw) -> Bool {
        let byte = try next()
        index += 1
        if byte == UInt8(ascii: bracket) { return false }
        guard byte == UInt8(ascii: ",") else { throw flaw("has a missing comma or bracket") }
        guard try next() != UInt8(ascii: bracket) else { throw flaw("has a comma before a closing bracket") }
        return true
    }

    /// The text of a string, from its opening quote to past its closing quote. Escapes are decoded for keys only.
    private mutating func string() throws(Flaw) -> String {
        let start = index
        index += 1
        while try byte() != UInt8(ascii: "\"") {
            guard bytes[index] >= 0x20 else { throw flaw("has a control character inside a text") }
            index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
        }
        index += 1
        let raw = Data(bytes[start..<index])
        let inner = String(decoding: raw.dropFirst().dropLast(), as: UTF8.self)
        guard raw.contains(UInt8(ascii: "\\")) else { return inner }
        return (try? JSONDecoder().decode(String.self, from: raw)) ?? inner
    }

    private mutating func word(_ text: String) throws(Flaw) {
        let end = index + text.utf8.count
        guard end <= bytes.count, bytes[index..<end].elementsEqual(text.utf8) else { throw flaw("has a word that is not JSON") }
        index = end
    }

    /// A number in JSON's grammar that Halo can write back with the same value: 15 significant digits at most.
    private mutating func number() throws(Flaw) {
        let start = index
        while index < bytes.count, "+-.eE0123456789".utf8.contains(bytes[index]) { index += 1 }
        let token = String(decoding: bytes[start..<index], as: UTF8.self)
        guard token.wholeMatch(of: /-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) != nil else {
            throw index == bytes.count ? endsEarly() : flaw("has text that is not JSON")
        }
        guard Self.keepsExactly(token) else { throw flaw("has a number that Halo cannot write back exactly") }
    }

    static func keepsExactly(_ token: String) -> Bool {
        let mantissa = token.prefix { $0 != "e" && $0 != "E" }.filter(\.isNumber)
        let significant = mantissa.drop { $0 == "0" }.reversed().drop { $0 == "0" }
        guard let value = Double(token), value.isFinite, value != 0 || significant.isEmpty else { return false }
        return significant.count <= 15
    }

    /// The next byte that is not a blank. A comment is a flaw, and so is the end of the file.
    private mutating func next() throws(Flaw) -> UInt8 {
        skipBlanks()
        let byte = try byte()
        guard byte != UInt8(ascii: "/") else { throw flaw("has a comment, which plain JSON does not allow") }
        return byte
    }

    private func byte() throws(Flaw) -> UInt8 {
        guard index < bytes.count else { throw endsEarly() }
        return bytes[index]
    }

    private mutating func skipBlanks() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    /// A flaw at the current byte, with its line.
    private func flaw(_ text: String) -> Flaw {
        Flaw(text: "line \(line) \(text)")
    }

    private func endsEarly() -> Flaw {
        Flaw(text: "it ends early on line \(line), as a file cut short or still being saved does")
    }

    private var line: Int {
        1 + bytes[..<min(index, bytes.count)].count { $0 == 0x0A }
    }
}

/// The provider link (§ Capabilities and link state). Chart 9 owns what follows from it.
enum LinkState: String, Sendable {
    case absent, hookless, hooked

    var capabilities: Capabilities {
        switch self {
        case .absent: []
        case .hookless: [.start, .resume, .subagents, .cost]
        // Decision 9.3: one SIGINT ends the session, so interrupt is not offered.
        case .hooked: [.permissions, .chat, .start, .resume, .subagents, .usageWindows, .cost, .tasks, .notifications]
        }
    }
}

/// Where Halo's hook entries point: the port and the token of the hook server.
struct HookAddress: Sendable, Equatable {
    let port: UInt16
    let token: String
}

/// What the link state is computed from.
struct LinkFacts: Sendable, Equatable {
    var installed = false        // a claude command or a ~/.claude folder exists
    var hooksPresent = false     // Halo's entries are in settings.json with the current port
    var policyBlocks = false     // a managed policy, or the person, turned user hooks off
    var serverBound = false
    var notifies = true          // Claude Code sends its own notifications (decision 9.7)

    var link: LinkState {
        guard installed else { return .absent }
        return hooksPresent && !policyBlocks && serverBound ? .hooked : .hookless
    }

    static func read(_ paths: ClaudePaths, _ address: HookAddress, bound: Bool) -> LinkFacts {
        let settings = SettingsFile.read(paths.settingsFile)
        let managed = SettingsFile.read(paths.managedSettingsFile)
        let folder = FileManager.default.fileExists(atPath: paths.claudeFolder.path)
        return LinkFacts(
            installed: folder || paths.binary != nil,
            hooksPresent: HookEntries.installed(in: settings, port: address.port, token: address.token),
            policyBlocks: managed["allowManagedHooksOnly"]?.bool == true || settings["disableAllHooks"]?.bool == true,
            serverBound: bound,
            notifies: settings["preferredNotifChannel"]?.string != "notifications_disabled"
        )
    }
}
