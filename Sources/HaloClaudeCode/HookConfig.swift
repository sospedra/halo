import Darwin
import Foundation

/// config.json in the data folder, mode 0600: the hook port and the token that every hook URL carries.
public struct HookConfig: Codable, Equatable, Sendable {
    /// The port of the first user's Halo, and the port of every dev run. A config that names another port keeps it.
    public static let port: UInt16 = 4256
    public static let devPort: UInt16 = 4257
    /// The ports Halo gave before 4256: 47600, 47601 for a dev run, then one of 47602 to 47999 per user.
    /// A config that names one of them takes a port of this build, and the hook entries follow at launch.
    public static let formerPorts: ClosedRange<UInt16> = 47600...47999

    public var port: UInt16
    public var token: String
    /// The tokens a New token replaced, so the next hooks step removes their entries.
    public var retired: [String]?

    public init(port: UInt16, token: String, retired: [String]? = nil) {
        self.port = port
        self.token = token
        self.retired = retired
    }

    /// The config one run uses. `problem` says why config.json stays as it is, such as text that does not parse:
    /// Halo then runs on `config` in memory and writes nothing, so the saved status line command and notification
    /// keys stay in the file.
    public struct Loaded: Equatable, Sendable {
        public var config: HookConfig
        public var problem: String?
    }

    /// The saved config. A missing port or token, and a port of an older build, gets a free port of this user's own
    /// and a fresh 256-bit token, saved first. A dev run always listens on the dev port, and its config says so,
    /// so `halo --dev` and the tap reach it.
    public static func load(from file: URL, dev: Bool = false, user: uid_t = getuid()) -> Loaded {
        let fields: [String: JSONValue]
        do {
            fields = try SettingsFile.fields(file)
        } catch {
            return Loaded(config: settled([:], dev: dev, user: user), problem: error.localizedDescription)
        }
        let config = settled(fields, dev: dev, user: user)
        guard config.written(into: fields) != fields else { return Loaded(config: config) }
        do {
            try config.save(to: file)
            return Loaded(config: config)
        } catch {
            return Loaded(config: config, problem: error.localizedDescription)
        }
    }

    /// The saved values, with a fresh port or token where one is missing, and the dev port in a dev run.
    static func settled(_ fields: [String: JSONValue], dev: Bool, user: uid_t) -> HookConfig {
        let named = fields[HaloConfig.portKey]?.number.flatMap { UInt16(exactly: $0) }
        let saved = named.flatMap { formerPorts.contains($0) ? nil : $0 }
        let token = fields[HaloConfig.tokenKey]?.string.flatMap { $0.isEmpty ? nil : $0 }
        let retired = fields["retired"]?.array.map { $0.compactMap(\.string) }
        let port = dev ? devPort : saved ?? HookPort.pick(user: user)
        return HookConfig(port: port, token: token ?? newToken(), retired: retired)
    }

    /// The fields of config.json with this port, token and retired tokens. Every other key stays.
    func written(into fields: [String: JSONValue]) -> [String: JSONValue] {
        var next = fields
        next[HaloConfig.portKey] = .number(Double(port))
        next[HaloConfig.tokenKey] = .string(token)
        next["retired"] = retired.map { .array($0.map(JSONValue.string)) }
        return next
    }

    /// Writes the port, the token and the retired tokens through the one safe writer. The provider's keys in the same
    /// file stay: the saved status line command and the saved notification keys. A config.json that does not parse
    /// is never written: the call throws the reason.
    public func save(to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try SettingsFile.edit(file, mode: 0o600) { $0 = written(into: $0) }
    }

    /// Settings › New token: a fresh token, and the old one retired.
    public mutating func renew() {
        retired = (retired ?? []) + [token]
        token = Self.newToken()
    }

    public static func newToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }
}

/// The hook port of a first run. The first user of a Mac starts at 4256, and each other user one place further,
/// and takes the first free port from there. So two users of one Mac get different ports, also when one of them
/// is not signed in at that moment. No user gets the dev port.
enum HookPort {
    static let ports: [UInt16] = [HookConfig.port] + Array(4258...4320)
    /// macOS gives its first user this id.
    static let firstUser = 501

    static func pick(user: uid_t) -> UInt16 {
        let count = ports.count
        let start = ((Int(user) - firstUser) % count + count) % count
        let ordered = ports[start...] + ports[..<start]
        return ordered.first(where: isFree) ?? ports[start]
    }

    /// True when nothing holds the port on 127.0.0.1.
    static func isFree(_ port: UInt16) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return bound == 0
    }
}
