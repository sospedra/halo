import Foundation

/// Reads the start of a transcript, for the C2 links of a resumed or forked session.
enum TranscriptHead {
    static let headSize = 256 * 1024
    static let copySources: Set<String> = ["fork", "resume"]
    static let messageTypes: Set<String> = ["user", "assistant"]

    /// The first message UUID of the transcript a SessionStart names, when the session may be a copy.
    static func firstUUID(forCopy hook: Hook) -> String? {
        guard hook.name == "SessionStart", copySources.contains(hook.body.text("source") ?? ""),
              let path = hook.body.text("transcript_path") else { return nil }
        return firstUUID(at: URL(filePath: path))
    }

    static func firstUUID(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: headSize) else { return nil }
        return head.split(separator: 0x0A).lazy.compactMap(messageUUID).first
    }

    static func messageUUID(_ line: Data) -> String? {
        let keys = KeyScanner.scan(line, keys: ["type", "uuid"])
        guard let type = keys.string("type"), messageTypes.contains(type) else { return nil }
        return keys.string("uuid")
    }
}
