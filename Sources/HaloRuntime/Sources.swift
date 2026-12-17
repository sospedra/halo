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
        case .mute(.node(let node), _), .hide(.node(let node), _), .end(let node): node
        case .start, .mute(.project, _), .hide(.project, _), .set, .park, .resumeParked: .core
        }
    }

    static func of(_ command: Command, in world: World) -> NodeID {
        switch command {
        case .decide(let permission, _): world.permissions[permission]?.node ?? .core
        case .deliver(let node, _), .resume(let node, _), .interrupt(let node), .end(let node, _): node
        case .start, .ownNotifications: .core
        }
    }
}

/// The store work that chart 10 and the settings ask of the runtime, through the events it reduced.
enum Chore: Equatable {
    case snapshot
    case prune(olderThan: Date)
    case erase
    case armSummary

    static let keepKey = "sessions.keepHistory"
    static let eraseKey = "privacy.eraseHistory"
    static let day: TimeInterval = 24 * 3600
    static let keptDays = 30.0

    /// Sessions › Keep history for: 7, 30 or 90 days.
    static func retention(_ settings: [String: SettingValue]) -> TimeInterval {
        guard case .number(let days)? = settings[keepKey], days > 0 else { return keptDays * day }
        return days * day
    }

    /// Chart 10 names its timers `snapshot` (every 5 min) and `sweep` (every hour). A quit saves a snapshot too.
    /// Live, a fired summary and a new summary time arm the next summary.
    init?(after event: Event, in world: World) {
        switch event.kind {
        case .timer(let id) where id == DailySummary.timer: self = .armSummary
        case .timer(let id) where id.chart == "core" && id.name == "snapshot": self = .snapshot
        case .timer(let id) where id.chart == "core" && id.name == "sweep": self = .prune(olderThan: event.at - Self.retention(world.settings))
        case .lifecycle(.quitRequested), .lifecycle(.drained): self = .snapshot
        case .lifecycle(.caughtUp): self = .armSummary
        case .intent(.set(let setting), _):
            guard let chore = Self.asked(setting, event, world) else { return nil }
            self = chore
        default: return nil
        }
    }

    /// A setting that asks for store work: erase now, prune to a shorter history now, or a new summary time.
    static func asked(_ setting: Setting, _ event: Event, _ world: World) -> Chore? {
        switch setting.key {
        case eraseKey where setting.value != .bool(false): .erase
        case keepKey: .prune(olderThan: event.at - retention(world.settings))
        case DailySummary.key: .armSummary
        default: nil
        }
    }
}

/// When the next daily summary is due, in local time. Nil when the setting is off.
enum SummaryClock {
    static func delay(_ settings: [String: SettingValue], now: Date, calendar: Calendar) -> Duration? {
        guard let time = DailySummary.time(settings) else { return nil }
        let wanted = DateComponents(hour: time.hour, minute: time.minute, second: 0)
        guard let next = calendar.nextDate(after: now, matching: wanted, matchingPolicy: .nextTime) else { return nil }
        return .milliseconds(Int64((next.timeIntervalSince(now) * 1000).rounded()))
    }
}
