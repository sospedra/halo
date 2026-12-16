import Foundation
import HaloKit

/// What the UI chart steps on: a key, a click or a World patch.
public enum UIEvent: ChartEvent, Sendable {
    case key(String)             // the key equivalent, such as "⌘1"
    case click(NodeID?)          // nil for a click on the sky
    case patch(WorldPatch)
    case timer(TimerID)          // an `after` row of a region

    public var trigger: Trigger {
        switch self {
        case .key: "key"
        case .click: "click"
        case .patch: "patch"
        case .timer: "timer"
        }
    }

    public var firedTimer: TimerID? {
        guard case .timer(let id) = self else { return nil }
        return id
    }
}

/// Chart 12. Six regions step in parallel on the same UIEvent. They hold view state only.
public enum UICharts {
    public static let view = Chart<EmptyContext, UIEvent>(id: "ui.view", initial: "graph", states: [:])
    public static let time = Chart<EmptyContext, UIEvent>(id: "ui.time", initial: "live", states: [:])
    public static let camera = Chart<EmptyContext, UIEvent>(id: "ui.camera", initial: "fit", states: [:])
    public static let inspector = Chart<EmptyContext, UIEvent>(id: "ui.inspector", initial: "closed", states: [:])
    public static let focus = Chart<EmptyContext, UIEvent>(id: "ui.focus", initial: "none", states: [:])
    public static let overlay = Chart<EmptyContext, UIEvent>(id: "ui.overlay", initial: "none", states: [:])

    public static var regions: [Chart<EmptyContext, UIEvent>] { [view, time, camera, inspector, focus, overlay] }
}
