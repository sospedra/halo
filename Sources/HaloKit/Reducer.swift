import Foundation

/// The one pure function of the core: the next World and what the runtime must do.
/// This stub only persists the event and publishes its time. The charts fill it in.
public func reduce(_ world: World, _ event: Event) -> (World, [Effect]) {
    var next = world
    next.at = event.at
    return (next, [.persist(event), .publish(WorldPatch(at: event.at))])
}
