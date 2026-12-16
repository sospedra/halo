import Foundation
import HaloKit

/// The pure core function the runtime runs. The app passes `HaloKit.reduce`. Tests pass their own.
public typealias Reduce = @Sendable (World, Event) -> (World, [Effect])

/// The store as the runtime needs it. `Store` saves a snapshot without saying which events it holds.
/// A journal also answers from where a restart or a seek must replay, so no event applies twice.
/// The app adds `extension SQLiteStore: Journal {}`.
public protocol Journal: Store {
    /// True when the log holds an event with this id.
    func contains(_ id: EventID) async throws -> Bool
    /// The newest snapshot, and every event stored after it, in the order they arrived.
    func restorePoint() async throws -> (world: World?, events: [Event])
    /// The newest snapshot at or before the moment, and the events after it up to the moment.
    func seekPoint(before moment: Date) async throws -> (world: World?, events: [Event])
    /// Drops the whole past: events, snapshots and their projections. Settings stay.
    func eraseHistory() async throws
}

/// The World after the events, applied in order. Effects are dropped, so a replay catches up in silence.
/// The events the live loop absorbs are skipped here too, so a replay and the live World agree.
public func replay(_ events: [Event], onto world: World, with reducer: Reduce) -> World {
    events.reduce(world) { Absorbed.holds($1) ? $0 : reducer($0, $1).0 }
}

/// The events the runtime stores and never reduces (decision 9.17).
public enum Absorbed {
    /// A provider's report of its own first scan. The runtime turns the last of them into one
    /// `lifecycle(.caughtUp)` from "halo".
    public static func holds(_ event: Event) -> Bool {
        event.kind == .lifecycle(.caughtUp) && event.provider != .halo
    }
}
