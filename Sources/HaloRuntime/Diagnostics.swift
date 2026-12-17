import Foundation
import HaloKit

/// Privacy › Export diagnostics: a plain text report of the World for a bug report. It holds the states,
/// counts and checks Halo runs on, and never a command, a path or message text. Names and folders can hold
/// any of those, so a node shows as its kind and a number.
public enum Diagnostics {
    /// What the report says about the app around the World.
    public struct About: Sendable {
        public var version: String
        public var system: String

        public init(version: String, system: String) {
            self.version = version
            self.system = system
        }
    }

    public static let redacted = "‹redacted›"

    public static func report(_ world: World, checks: [ProviderID: [Check]], about: About) -> String {
        let sections = [header(world, about), links(world), nodes(world), edges(world), usage(world), settings(world), health(checks)]
        return sections.map { $0.joined(separator: "\n") }.joined(separator: "\n\n") + "\n"
    }

    static func header(_ world: World, _ about: About) -> [String] {
        ["Halo diagnostics", "Halo \(about.version) · \(about.system)", "World at \(stamp(world.at)) · core \(world.core)"]
    }

    static func links(_ world: World) -> [String] {
        let providers = world.providers.keys.sorted { $0.raw < $1.raw }.map { id in
            "\(id.raw): link \(world.providers[id] ?? "") · notices \(world.notices[id] ?? "")"
        }
        let setup = world.setup.keys.sorted().map { "setup \($0): \(world.setup[$0] ?? "")" }
        return ["Providers"] + providers + setup
    }

    /// One line per node: its kind, a number, its state and its flags. Tokens and cost, as counts.
    static func nodes(_ world: World) -> [String] {
        let sorted = world.nodes.values.sorted { ($0.kind.rawValue, $0.since, $0.id.raw) < ($1.kind.rawValue, $1.since, $1.id.raw) }
        let lines = sorted.enumerated().map { index, node in
            let flags = node.flags.map(\.rawValue).sorted().joined(separator: ",")
            let tokens = node.facts.tokens.map { "\($0.input + $0.output) tokens" } ?? "no tokens"
            return "\(node.kind.rawValue) \(index + 1): \(node.state) [\(flags)] · \(tokens)"
        }
        return ["Nodes (\(world.nodes.count))"] + lines
    }

    static func edges(_ world: World) -> [String] {
        let kinds = Dictionary(grouping: world.edges.values, by: \.kind.rawValue).mapValues(\.count)
        let asks = Dictionary(grouping: world.permissions.values, by: \.state).mapValues(\.count)
        return ["Edges"] + kinds.keys.sorted().map { "\($0): \(kinds[$0] ?? 0)" }
            + ["Permissions"] + asks.keys.sorted().map { "\($0): \(asks[$0] ?? 0)" }
            + ["Composer messages: \(world.sends.count)"]
    }

    static func usage(_ world: World) -> [String] {
        ["Usage"] + world.usage.map { window in
            "\(window.name): \(window.used.flatMap { Int(exactly: ($0 * 100).rounded()) }.map { "\($0)%" } ?? "unknown") · \(window.state)"
        }
    }

    /// Settings with a short word for a value show it. A folder, a pattern or any other text is left out.
    static func settings(_ world: World) -> [String] {
        ["Settings"] + world.settings.keys.sorted().map { key in "\(key) = \(value(world.settings[key]))" }
    }

    static func value(_ setting: SettingValue?) -> String {
        switch setting {
        case .bool(let on): "\(on)"
        case .number(let number): "\(number)"
        case .text(let text): isWord(text) ? text : redacted
        case nil: ""
        }
    }

    /// A choice such as "mesh", "24h" or "18:00", with no path, space or command in it.
    static func isWord(_ text: String) -> Bool {
        text.count <= 12 && text.allSatisfy { $0.isLetter || $0.isNumber || $0 == ":" || $0 == "." }
    }

    /// Each provider's checks. A detail can name a path, so a word with a slash in it is left out.
    static func health(_ checks: [ProviderID: [Check]]) -> [String] {
        ["Checks"] + checks.keys.sorted { $0.raw < $1.raw }.flatMap { id in
            (checks[id] ?? []).map { "\(id.raw) · \($0.name): \($0.passed ? "passed" : "failed") · \(clean($0.detail))" }
        }
    }

    static func clean(_ detail: String) -> String {
        detail.split(separator: " ").map { $0.contains("/") || $0.hasPrefix("~") ? redacted : String($0) }.joined(separator: " ")
    }

    static func stamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
