import Foundation
import HaloKit

/// What the UI chart steps on: a key, a click, a World patch, or a change the window's own controls made.
public enum UIEvent: ChartEvent, Sendable {
    case key(String)             // the key equivalent, such as "⌘1"
    case click(NodeID?)          // nil for a click on the sky
    case patch(WorldPatch)
    case timer(TimerID)          // an `after` row of a region
    case camera                  // the person panned or zoomed
    case scrub                   // a drag on the History timeline
    case panel(NodeID?)          // the inspector's own controls showed a node, or closed the panel
    case composer(Bool)          // the composer took the keyboard, or gave it back
    case card(PermissionID)      // a click on a permission card
    case onboarding(Int?)        // the onboarding opened at a step, or ended
    case sessionStarted          // the agent took a start, so the new session sheet closes

    public var trigger: Trigger {
        switch self {
        case .key: "key"
        case .click: "click"
        case .patch: "patch"
        case .timer: "timer"
        case .camera: "camera"
        case .scrub: "scrub"
        case .panel: "panel"
        case .composer: "composer"
        case .card: "card"
        case .onboarding: "onboarding"
        case .sessionStarted: "sessionStarted"
        }
    }

    public var firedTimer: TimerID? {
        guard case .timer(let id) = self else { return nil }
        return id
    }
}

/// The commands the UI chart reads, by their name in the default KeyMap. The window's router turns a remapped
/// key into this name, so the rows below never change with Settings.
public enum UIKeys {
    public static let graph = KeyCommand.graph.name, history = KeyCommand.history.name, live = KeyCommand.live.name
    public static let fit = KeyCommand.fit.name, zoomIn = KeyCommand.zoomIn.name, zoomOut = KeyCommand.zoomOut.name
    public static let inspector = KeyCommand.inspector.name, open = KeyCommand.open.name
    public static let escape = KeyCommand.close.name, space = KeyCommand.quickLook.name
    public static let search = KeyCommand.search.name, filter = KeyCommand.filter.name
    public static let shortcuts = KeyCommand.shortcuts.name, needsYou = KeyCommand.needsYou.name, reply = KeyCommand.reply.name
    public static let newSession = KeyCommand.newSession.name
    public static let next = KeyCommand.next.name, previous = KeyCommand.previous.name
    public static let left = KeyCommand.left.name, right = KeyCommand.right.name, up = KeyCommand.up.name, down = KeyCommand.down.name

    /// The inspector also knows ↩ and ⌘I, but they move the inspector region, so the chart takes them first.
    public static let chartOwned: Set<String> = [open, inspector]

    /// A key with ⌘ or ⌃, or esc. A text field takes every other key first.
    public static func isCommand(_ key: String) -> Bool {
        KeyChord(key)?.isCommand ?? false
    }
}

/// What the guards and actions of the six regions read and write.
/// `regions` holds every region's state before the event, so the regions step in parallel on one event.
public struct UIContext: ChartInstance, Sendable, Equatable {
    public var instance: String { "window" }
    public var regions: [String: StatePath] = [:]
    public var inspected: NodeID?
    public var focused: NodeID?
    public var card: PermissionID?
    public var step: Int?
    public var fits = 0                  // counts each entry to fit, so the window fits again on ⌘0
    public var map = FocusMap()

    public init() {}

    func region(_ id: String) -> StatePath { regions[id] ?? "" }

    /// Copies the fields one region owns from its own step.
    mutating func take(_ local: UIContext, from region: String) {
        switch region {
        case UICharts.inspector.id: inspected = local.inspected
        case UICharts.focus.id: (focused, card) = (local.focused, local.card)
        case UICharts.overlay.id: step = local.step
        case UICharts.camera.id: fits = local.fits
        default: break
        }
    }
}

typealias UIRow = Transition<UIContext, UIEvent>
typealias UINode = StateNode<UIContext, UIEvent>
typealias UIGuard = @Sendable (UIContext, UIEvent) -> Bool
typealias UIAction = Action<UIContext, UIEvent>

/// Chart 12. Six regions step in parallel on the same UIEvent. They hold view state only.
public enum UICharts {
    public static let view = Chart<UIContext, UIEvent>(id: "ui.view", initial: "graph", states: [
        "graph": UINode(on: ["key": [UIRow(to: "history", when: When.key(UIKeys.history))]]),
        "history": UINode(on: [
            "key": [UIRow(to: "graph", when: When.key(UIKeys.graph))],
            "click": [UIRow(to: "graph", when: When.clickedNode)],
        ]),
    ])

    /// Entering graph sets time to live: ⌘1 is a row of this region too.
    public static let time = Chart<UIContext, UIEvent>(id: "ui.time", initial: "live", states: [
        "live": UINode(on: [
            "scrub": [UIRow(to: "replay.paused")],
            "key": [UIRow(to: "replay.paused", when: When.all(When.keys([UIKeys.left, UIKeys.right]), When.inHistory, When.noOverlay))],
        ]),
        "replay.paused": UINode(on: [
            "scrub": [UIRow(to: "replay.paused")],
            "click": Rows.leaveHistory,
            "key": Rows.leaveReplay + [UIRow(to: "replay.playing", when: When.all(When.key(UIKeys.space), When.inHistory, When.noOverlay))],
        ]),
        "replay.playing": UINode(on: [
            "scrub": [UIRow(to: "replay.paused")],
            "click": Rows.leaveHistory,
            "key": Rows.leaveReplay + [
                UIRow(to: "replay.paused", when: When.all(When.keys([UIKeys.space, UIKeys.left, UIKeys.right]), When.inHistory, When.noOverlay)),
            ],
        ]),
    ])

    public static let camera = Chart<UIContext, UIEvent>(id: "ui.camera", initial: "fit", states: [
        "fit": UINode(on: ["key": Rows.cameraKeys, "camera": [UIRow(to: "free")]], entry: [Act.countFit]),
        "free": UINode(on: ["key": Rows.cameraKeys]),
        "following": UINode(on: ["key": Rows.cameraKeys, "camera": [UIRow(to: "free")]]),
    ])

    public static let inspector = Chart<UIContext, UIEvent>(id: "ui.inspector", initial: "closed", states: [
        "closed": UINode(on: [
            "click": [UIRow(to: "open", when: When.clickedNode, run: [Act.inspectClicked])],
            "panel": [UIRow(to: "open", when: When.panelShows, run: [Act.inspectPanel])],
            "key": [
                UIRow(to: "open", when: When.all(When.key(UIKeys.open), When.hasFocusedNode, When.noOverlay), run: [Act.inspectFocused]),
                UIRow(to: "open", when: When.all(When.key(UIKeys.inspector), When.hasTarget), run: [Act.inspectTarget]),
            ],
        ]),
        "open": UINode(on: [
            "click": [UIRow(to: "open", when: When.clickedNode, run: [Act.inspectClicked])],
            "panel": [UIRow(to: "open", when: When.panelShows, run: [Act.inspectPanel]), UIRow(to: "closed")],
            "key": [
                UIRow(to: "closed", when: When.key(UIKeys.inspector)),
                UIRow(to: "closed", when: When.all(When.key(UIKeys.escape), When.noOverlay, When.notComposing)),
                UIRow(to: "open", when: When.all(When.key(UIKeys.open), When.hasFocusedNode, When.noOverlay), run: [Act.inspectFocused]),
            ],
            "patch": [UIRow(to: "closed", when: When.removesInspected)],
        ]),
    ])

    public static let focus = Chart<UIContext, UIEvent>(id: "ui.focus", initial: "none", states: [
        "none": UINode(on: ["key": Rows.focusMoves, "click": Rows.focusClicks, "card": Rows.focusCard, "composer": Rows.focusComposer]),
        "node": UINode(on: [
            "key": Rows.focusMoves + [UIRow(to: "none", when: When.all(When.key(UIKeys.escape), When.nothingAbove), run: [Act.clearFocus])],
            "click": Rows.focusClicks, "card": Rows.focusCard, "composer": Rows.focusComposer,
            "patch": [UIRow(to: "none", when: When.removesFocused, run: [Act.clearFocus])],
        ]),
        "card": UINode(on: [
            "key": Rows.focusMoves + [UIRow(to: "node", when: When.all(When.key(UIKeys.escape), When.nothingAbove), run: [Act.clearCard])],
            "click": Rows.focusClicks, "card": Rows.focusCard, "composer": Rows.focusComposer,
            "patch": [UIRow(to: "none", when: When.removesFocused, run: [Act.clearFocus])],
        ]),
        "composer": UINode(on: [
            "composer": [UIRow(to: "node", when: When.leavesComposer(withNode: true)), UIRow(to: "none", when: When.leavesComposer(withNode: false))],
            "key": [
                UIRow(to: "node", when: When.all(When.key(UIKeys.escape), When.noOverlay, When.hasFocusedNode)),
                UIRow(to: "none", when: When.all(When.key(UIKeys.escape), When.noOverlay)),
            ],
            "click": Rows.focusClicks,
        ]),
    ])

    public static let overlay = Chart<UIContext, UIEvent>(id: "ui.overlay", initial: "none", states: [
        "none": UINode(on: ["key": Rows.overlayOpens, "onboarding": Rows.onboardingOpens]),
        "search": Rows.overlay(closedBy: UIKeys.search),
        "filter": Rows.overlay(closedBy: UIKeys.filter),
        "shortcuts": Rows.overlay(closedBy: UIKeys.shortcuts),
        "quickLook": Rows.overlay(closedBy: UIKeys.space),
        "onboarding": UINode(on: ["onboarding": [
            UIRow(to: "onboarding", when: When.onboardingStep, run: [Act.keepStep]),
            UIRow(to: "none", run: [Act.endStep]),
        ]]),
        "newSession": Rows.newSession,
    ])

    public static var regions: [Chart<UIContext, UIEvent>] { [view, time, camera, inspector, focus, overlay] }

    /// The camera, the inspector and the focus belong to the graph.
    static let graphRegions: Set<String> = [camera.id, inspector.id, focus.id]

    /// While History shows, the graph's regions hold their states, so ⌘1 returns to the graph as it was.
    /// A World patch still reaches them, and so does a click on a live node, which returns to the graph.
    static func holds(_ region: String, _ event: UIEvent, in context: UIContext) -> Bool {
        guard graphRegions.contains(region), When.inHistory(context, event) else { return false }
        if case .patch = event { return false }
        return event.clickedNode == nil
    }
}

/// Rows that several states share.
enum Rows {
    static let leaveReplay = [UIRow(to: "live", when: When.keys([UIKeys.live, UIKeys.graph]))]
    /// A click on a live node from History, such as a search result, returns to the graph, so time is live.
    static let leaveHistory = [UIRow(to: "live", when: When.all(When.clickedNode, When.inHistory))]

    static let cameraKeys = [
        UIRow(to: "fit", when: When.key(UIKeys.fit)),
        UIRow(to: "following", when: When.all(When.key(UIKeys.live), When.inGraph)),
        UIRow(to: "free", when: When.keys([UIKeys.zoomIn, UIKeys.zoomOut])),
    ]

    static let focusMoves = [
        UIRow(to: "node", when: When.all(When.inGraph, When.noOverlay, When.moves), run: [Act.move]),
        UIRow(to: "node", when: When.all(When.key(UIKeys.needsYou), When.needsYouWaits), run: [Act.nextNeedingYou]),
        UIRow(to: "composer", when: When.all(When.key(UIKeys.reply), When.hasFocusedNode)),
    ]

    static let focusClicks = [
        UIRow(to: "node", when: When.clickedNode, run: [Act.focusClicked]),
        UIRow(to: "none", run: [Act.clearFocus]),
    ]

    static let focusCard = [UIRow(to: "card", run: [Act.focusCard])]
    static let focusComposer = [UIRow(to: "composer", when: When.takesComposer)]

    /// The overlays a ⌘ key opens.
    static let commandOverlayOpens = [
        UIRow(to: "search", when: When.key(UIKeys.search)),
        UIRow(to: "filter", when: When.key(UIKeys.filter)),
        UIRow(to: "shortcuts", when: When.key(UIKeys.shortcuts)),
        UIRow(to: "newSession", when: When.key(UIKeys.newSession)),
    ]

    static let overlayOpens = commandOverlayOpens + [
        UIRow(to: "quickLook", when: When.all(When.key(UIKeys.space), When.inGraph, When.hasFocusedNode)),
    ]

    static let onboardingOpens = [UIRow(to: "onboarding", when: When.onboardingStep, run: [Act.keepStep])]

    /// The new session sheet (K30) closes on esc, on its own key, and on a start the agent took.
    /// A ⌘ key of another overlay replaces it. Space types in its fields, so it never opens Quick Look.
    static let newSession = UINode(on: [
        "key": [UIRow(to: "none", when: When.keys([UIKeys.escape, UIKeys.newSession]))] + commandOverlayOpens,
        "sessionStarted": [UIRow(to: "none")],
        "onboarding": onboardingOpens,
    ])

    /// An open overlay closes on esc or on its own key. Another overlay's key replaces it: one is open at a time.
    static func overlay(closedBy key: String) -> UINode {
        UINode(on: [
            "key": [UIRow(to: "none", when: When.keys([UIKeys.escape, key]))] + overlayOpens,
            "onboarding": onboardingOpens,
        ])
    }
}
