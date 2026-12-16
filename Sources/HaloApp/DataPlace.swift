import Foundation

/// Where one run keeps its database, config and transcript offsets. A replay keeps them in a temporary folder.
struct DataPlace {
    let folder: URL
    let temporary: Bool

    var database: URL { folder.appending(path: "halo.db") }
    var config: URL { folder.appending(path: "config.json") }
    var offsets: URL { folder.appending(path: "offsets.json") }

    static func of(_ options: LaunchOptions) -> DataPlace {
        if options.replay != nil {
            return DataPlace(folder: .temporaryDirectory.appending(path: "halo-replay-\(UUID().uuidString)"), temporary: true)
        }
        return DataPlace(folder: .applicationSupportDirectory.appending(path: options.dev ? "Halo-dev" : "Halo"), temporary: false)
    }

    /// Removes a temporary folder. A kept folder stays.
    func clean() {
        guard temporary else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}

/// config.json in the data folder, mode 0600: the hook port and the token that every hook URL carries.
struct AppConfig: Codable, Equatable {
    static let port: UInt16 = 47600
    static let devPort: UInt16 = 47601

    var port: UInt16
    var token: String
    /// The tokens a New token replaced, so the next hooks step removes their entries.
    var retired: [String]?

    /// The saved config. Without one, a new config with a fresh 256-bit token, saved first.
    static func load(from file: URL) throws -> AppConfig {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(AppConfig.self, from: data) {
            return saved
        }
        let fresh = AppConfig(port: port, token: newToken())
        try fresh.save(to: file)
        return fresh
    }

    func save(to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let written = FileManager.default.createFile(atPath: file.path, contents: try encoder.encode(self), attributes: [.posixPermissions: 0o600])
        guard written else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path]) }
    }

    /// Settings › New token: a fresh token, and the old one retired.
    mutating func renew() {
        retired = (retired ?? []) + [token]
        token = Self.newToken()
    }

    static func newToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }
}
