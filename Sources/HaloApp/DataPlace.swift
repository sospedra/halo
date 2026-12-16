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
    /// A dev run always listens on the dev port, and its config says so, so `halo --dev` and the tap reach it.
    static func load(from file: URL, dev: Bool = false) throws -> AppConfig {
        let wanted = dev ? devPort : nil
        guard let data = try? Data(contentsOf: file), var saved = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            let fresh = AppConfig(port: wanted ?? port, token: newToken())
            try fresh.save(to: file)
            return fresh
        }
        guard let wanted, saved.port != wanted else { return saved }
        saved.port = wanted
        try saved.save(to: file)
        return saved
    }

    /// Writes the port, the token and the retired tokens. The provider's keys in the same file stay:
    /// the saved status line command and the saved notification keys.
    func save(to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var fields = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        fields["port"] = Int(port)
        fields["token"] = token
        fields["retired"] = retired
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let written = FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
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
