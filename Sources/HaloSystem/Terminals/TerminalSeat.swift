import Darwin
import Foundation

/// Where a session's process sits: its terminal device, the app above it, and what its terminal set for it.
public struct TerminalSeat: Sendable, Equatable {
    /// Such as /dev/ttys003.
    public var tty: String
    /// The bundle identifier of the app that owns the process tree. Nil under a server that launchd adopted.
    public var app: String?
    var environment: [String: String]
    var hostEnvironment: [String: String]

    /// A variable the terminal set for this pane. Nil for one the terminal's own process holds too:
    /// that one came from where the terminal started, such as the pane that launched a background service.
    func set(_ name: String) -> String? {
        let value = environment[name]
        return value == hostEnvironment[name] ? nil : value
    }

    /// A variable of the session, whoever set it.
    func value(_ name: String) -> String? {
        environment[name]
    }
}

/// Reads the seat of a process with one walk up its parents, and brings an app to the front.
/// Every bridge takes one, so a test drives the bridges with no real process and no real app.
public struct TerminalProbe: Sendable {
    static let depth = 32

    private let reader: any ProcessReader
    private let apps: any RunningApps
    private let own: Int32

    /// `own` is the process that asks. A session below it has no terminal app of its own.
    public init(reader: any ProcessReader = DarwinProcessReader(), apps: any RunningApps = NoApps(), own: Int32 = getpid()) {
        self.reader = reader
        self.apps = apps
        self.own = own
    }

    /// Nil for a process with no terminal, such as a background session.
    public func seat(of pid: Int32) -> TerminalSeat? {
        guard let tty = reader.tty(of: pid) else { return nil }
        let ancestors = ancestors(of: pid)
        let host = ancestors.first { reader.tty(of: $0) != tty }
        return TerminalSeat(
            tty: TerminalTTY.path(tty),
            app: ancestors.lazy.compactMap(apps.bundle).first,
            environment: reader.environment(of: pid),
            hostEnvironment: host.map(reader.environment) ?? [:]
        )
    }

    /// False with no app to activate.
    func activate(_ bundle: String?) async -> Bool {
        guard let bundle else { return false }
        return await apps.activate(bundle)
    }

    /// The parents of a process, nearest first. The walk ends at launchd, at Halo itself and at `depth`.
    private func ancestors(of pid: Int32) -> [Int32] {
        let parents = sequence(first: pid, next: reader.parent).dropFirst()
        return Array(parents.prefix(Self.depth).prefix { $0 > 1 && $0 != own })
    }
}
