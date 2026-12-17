import Darwin
import Foundation

/// config.json in the data folder, mode 0600: the hook port and the token that every hook URL carries.
public struct HookConfig: Codable, Equatable, Sendable {
    /// The port that every user shared before each got their own. A config that names it keeps it.
    public static let port: UInt16 = 47600
    public static let devPort: UInt16 = 47601

    public var port: UInt16
    public var token: String
    /// The tokens a New token replaced, so the next hooks step removes their entries.
    public var retired: [String]?

    public init(port: UInt16, token: String, retired: [String]? = nil) {
        self.port = port
        self.token = token
        self.retired = retired
    }

    /// The saved config. Without one, a new config with a free port of this user's own and a fresh 256-bit token,
    /// saved first. A dev run always listens on the dev port, and its config says so, so `halo --dev` and the tap reach it.
    public static func load(from file: URL, dev: Bool = false, user: uid_t = getuid()) throws -> HookConfig {
        let wanted = dev ? devPort : nil
        guard let data = try? Data(contentsOf: file), var saved = try? JSONDecoder().decode(HookConfig.self, from: data) else {
            let fresh = HookConfig(port: wanted ?? HookPort.pick(user: user), token: newToken())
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
    public func save(to file: URL) throws {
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
    public mutating func renew() {
        retired = (retired ?? []) + [token]
        token = Self.newToken()
    }

    public static func newToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }
}

/// The hook port of a first run. Each user starts at another place in the band and takes the first free port,
/// so two users of one Mac get different ports, also when one of them is not signed in at that moment.
enum HookPort {
    static let band: ClosedRange<UInt16> = 47602...47999

    static func pick(user: uid_t) -> UInt16 {
        let size = UInt32(band.count)
        let start = UInt32(user) % size
        let ports = (0..<size).lazy.map { UInt16(UInt32(band.lowerBound) + (start + $0) % size) }
        return ports.first(where: isFree) ?? UInt16(UInt32(band.lowerBound) + start)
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
