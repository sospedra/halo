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
}

/// The World after the events, applied in order. Effects are dropped, so a replay catches up in silence.
public func replay(_ events: [Event], onto world: World, with reducer: Reduce) -> World {
    events.reduce(world) { reducer($0, $1).0 }
}
