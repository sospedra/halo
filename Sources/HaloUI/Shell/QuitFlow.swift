import Foundation
import HaloKit

/// What a quit does first (round 1, item 5). With no live session, or with the warning off, Halo quits at once.
public enum QuitPlan: Sendable, Equatable {
    case quit
    case ask(QuitQuestion)

    public static let warnKey = "general.warnBeforeQuit"

    public static func make(_ world: World) -> QuitPlan {
        let live = world.liveSessions.count
        guard live > 0, ShellSettings.flag(warnKey, in: world.settings) else { return .quit }
        return .ask(QuitQuestion(live: live))
    }
}

/// The quit dialog: its words and its three buttons.
public struct QuitQuestion: Sendable, Equatable {
    public let live: Int

    public init(live: Int) { self.live = live }

    public var title: String { "Quit Halo?" }

    public var message: String {
        live == 1 ? "1 session is running." : "\(live) sessions are running."
    }

    public static let box = "Do not ask again"
}

public enum QuitChoice: String, Sendable, CaseIterable {
    case quit, quitAndEnd, cancel

    public var title: String {
        switch self {
        case .quit: "Quit Halo"
        case .quitAndEnd: "Quit and end sessions"
        case .cancel: "Cancel"
        }
    }
}

/// The answer to the quit dialog: what the core must hear before Halo quits, and whether Halo quits.
public struct QuitAnswer: Sendable, Equatable {
    public let choice: QuitChoice
    public let doNotAskAgain: Bool

    public init(_ choice: QuitChoice, doNotAskAgain: Bool = false) {
        self.choice = choice
        self.doNotAskAgain = doNotAskAgain
    }

    public var quits: Bool { choice != .cancel }

    /// A ticked box counts only with a quit. Quit and end sessions parks every live session.
    public var intents: [Intent] {
        guard quits else { return [] }
        let box: [Intent] = doNotAskAgain ? [.set(Setting(key: QuitPlan.warnKey, value: .bool(false)))] : []
        return box + (choice == .quitAndEnd ? [.park] : [])
    }
}
