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

    /// The file in `folder` whose first line carries the agent's id.
    static func file(in folder: URL, agent: String) -> URL? {
        let named = folder.appending(path: "agent-\(agent).jsonl")
        if FileManager.default.fileExists(atPath: named.path) { return named }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "jsonl" }.first { firstAgentID(at: $0) == agent }
    }

    static func firstAgentID(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: headSize)) ?? nil
        let first = head?.split(separator: Byte.newline).first.map { Data($0) }
        return first.flatMap { KeyScanner.scan($0, keys: ["agentId"]).string("agentId") }
    }
}
