import Foundation
import HaloKit

public enum UITime: Sendable, Equatable { case live, paused, playing }
public enum CameraMode: Sendable, Equatable { case fit, free, following }

public enum UIFocus: Sendable, Equatable {
    case none
    case node(NodeID)
    case card(PermissionID)
    case composer
}

public enum UIOverlay: Sendable, Equatable {
    case none, search, filter, shortcuts, quickLook, newSession
    case onboarding(Int)
}

/// The six regions of chart 12 and their context. Every event steps each region once, in parallel:
/// the guards of all six read the states from before the event. The window reads only the facts below.
public struct UIMachine: Sendable, Equatable {
    public private(set) var states: [String: StatePath]
    public private(set) var context = UIContext()

    public init() {
        states = Dictionary(uniqueKeysWithValues: UICharts.regions.map { ($0.id, $0.initial) })
    }

    @discardableResult
    public mutating func handle(_ event: UIEvent) -> [Effect] {
        var before = context
        before.regions = states
        var after = before
        var effects: [Effect] = []
        for chart in UICharts.regions where !UICharts.holds(chart.id, event, in: before) {
            var local = before
            let (next, produced) = step(chart, from: states[chart.id] ?? chart.initial, &local, event)
            states[chart.id] = next
            after.take(local, from: chart.id)
            effects += produced
        }
        context = after
        return effects
    }

    /// The positions and the priority order that arrows, ⇥ and ⌘J read.
    public mutating func update(_ map: FocusMap) {
        context.map = map
    }

    // MARK: - Facts

    public var isHistory: Bool { states[UICharts.view.id] == "history" }

    public var time: UITime {
        switch states[UICharts.time.id] {
        case "replay.playing": .playing
        case "replay.paused": .paused
        default: .live
        }
    }

    public var camera: CameraMode {
        switch states[UICharts.camera.id] {
        case "free": .free
        case "following": .following
        default: .fit
        }
    }

    /// How many times the camera entered fit. A change asks the window to fit again.
    public var fits: Int { context.fits }

    /// The node the inspector shows, nil while it is closed.
    public var inspected: NodeID? {
        states[UICharts.inspector.id] == "open" ? context.inspected : nil
    }

    /// The node keys act on: the focused node, also while its card or the composer has the keyboard.
    public var focusedNode: NodeID? {
        states[UICharts.focus.id] == "none" ? nil : context.focused
    }

    public var focus: UIFocus {
        switch states[UICharts.focus.id] {
        case "node": context.focused.map(UIFocus.node) ?? .none
        case "card": context.card.map(UIFocus.card) ?? .none
        case "composer": .composer
        default: .none
        }
    }

    public var overlay: UIOverlay {
        switch states[UICharts.overlay.id] {
        case "search": .search
        case "filter": .filter
        case "shortcuts": .shortcuts
        case "quickLook": .quickLook
        case "newSession": .newSession
        case "onboarding": .onboarding(context.step ?? 1)
        default: .none
        }
    }
}
