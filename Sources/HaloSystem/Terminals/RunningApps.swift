import Foundation

/// The apps that run on this Mac. HaloApp answers from AppKit. A test injects its own.
public protocol RunningApps: Sendable {
    /// The bundle identifier of the app this process is. Nil for a helper, a server or a plain process.
    func bundle(of pid: Int32) -> String?
    /// Brings a running app to the front. False when it does not run. It never launches an app.
    func activate(_ bundle: String) async -> Bool
}

/// A Mac with no app, for a run that touches no window, such as a replay.
public struct NoApps: RunningApps {
    public init() {}
    public func bundle(of pid: Int32) -> String? { nil }
    public func activate(_ bundle: String) async -> Bool { false }
}
