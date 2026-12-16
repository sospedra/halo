import Foundation
import HaloKit

/// Where an event comes from. The runtime gives an id and a time to the events it makes itself.
enum Source: Sendable {
    case event(Event)                       // a provider, or a test
    case intent(Intent, SurfaceID)          // a surface, through the hub
    case timer(TimerID)                     // the scheduler
    case answer(Command, CommandResult)     // a provider's answer to a command
    case lifecycle(Lifecycle)               // the runtime's own start and quit
}

extension NodeID {
    /// The subject of events about the app as a whole.
    static let core = NodeID("halo/core")
}

extension ProviderID {
    /// The provider of the events Halo makes itself.
    static let halo = ProviderID("halo")
}

/// The node an intent or a command is about. History lists the event under it.
enum Subject {
    static func of(_ intent: Intent, in world: World) -> NodeID {
        switch intent {
        case .decide(let permission, _): world.permissions[permission]?.node ?? .core
        case .send(let node, _, _), .resume(let node, _), .interrupt(let node), .focusTerminal(let node), .rename(let node, _): node
        case .mute(.node(let node), _): node
        case .start, .mute(.project, _), .set: .core
        }
    }

    static func of(_ command: Command, in world: World) -> NodeID {
        switch command {
        case .decide(let permission, _): world.permissions[permission]?.node ?? .core
        case .deliver(let node, _), .resume(let node, _), .interrupt(let node): node
        case .start, .ownNotifications: .core
        }
    }
}

/// The store work that chart 10 asks of the runtime, through the events it reduced.
enum Chore: Equatable {
    case snapshot
    case prune(olderThan: Date)

    static let retention: TimeInterval = 30 * 24 * 3600

    /// Chart 10 names its timers `snapshot` (every 5 min) and `sweep` (every hour). A quit saves a snapshot too.
    init?(after event: Event) {
        switch event.kind {
        case .timer(let id) where id.chart == "core" && id.name == "snapshot": self = .snapshot
        case .timer(let id) where id.chart == "core" && id.name == "sweep": self = .prune(olderThan: event.at - Self.retention)
        case .lifecycle(.quitRequested), .lifecycle(.drained): self = .snapshot
        default: return nil
        }
    }
}
