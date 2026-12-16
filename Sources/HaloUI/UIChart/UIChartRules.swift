import Foundation
import HaloKit

extension UIEvent {
    var keyName: String? {
        guard case .key(let key) = self else { return nil }
        return key
    }

    var clickedNode: NodeID? {
        guard case .click(let node) = self else { return nil }
        return node
    }

    var removedNodes: [NodeID] {
        guard case .patch(let patch) = self else { return [] }
        return patch.removedNodes
    }
}

/// The guards of the UI chart. They read the regions as they stood before the event.
enum When {
    static func key(_ key: String) -> UIGuard { { _, event in event.keyName == key } }
    static func keys(_ keys: [String]) -> UIGuard { { _, event in event.keyName.map(keys.contains) ?? false } }
    static func all(_ guards: UIGuard...) -> UIGuard { { context, event in guards.allSatisfy { $0(context, event) } } }

    static let inGraph: UIGuard = { context, _ in context.region(UICharts.view.id) == "graph" }
    static let inHistory: UIGuard = { context, _ in context.region(UICharts.view.id) == "history" }
    static let noOverlay: UIGuard = { context, _ in context.region(UICharts.overlay.id) == "none" }
    static let notComposing: UIGuard = { context, _ in context.region(UICharts.focus.id) != "composer" }

    /// Esc clears the node focus last: after the overlay, the composer and the inspector.
    static let nothingAbove: UIGuard = { context, event in
        noOverlay(context, event) && context.region(UICharts.inspector.id) == "closed"
    }

    static let hasFocusedNode: UIGuard = { context, _ in context.focused != nil }
    static let hasTarget: UIGuard = { context, _ in (context.focused ?? context.inspected) != nil }
    static let clickedNode: UIGuard = { _, event in event.clickedNode != nil }
    static let moves: UIGuard = { context, event in Act.moveTarget(context, event) != nil }
    static let needsYouWaits: UIGuard = { context, _ in context.map.nextNeedingYou(after: context.focused) != nil }

    static let panelShows: UIGuard = { _, event in
        guard case .panel(let node) = event else { return false }
        return node != nil
    }

    static let takesComposer: UIGuard = { _, event in
        guard case .composer(let on) = event else { return false }
        return on
    }

    static func leavesComposer(withNode: Bool) -> UIGuard {
        { context, event in
            guard case .composer(let on) = event, !on else { return false }
            return (context.focused != nil) == withNode
        }
    }

    static let onboardingStep: UIGuard = { _, event in
        guard case .onboarding(let step) = event else { return false }
        return step != nil
    }

    static func newSession(_ open: Bool) -> UIGuard {
        { _, event in
            guard case .newSession(let opens) = event else { return false }
            return opens == open
        }
    }

    static let removesInspected: UIGuard = { context, event in context.inspected.map(event.removedNodes.contains) ?? false }
    static let removesFocused: UIGuard = { context, event in context.focused.map(event.removedNodes.contains) ?? false }
}

/// The actions of the UI chart. Each writes only the fields its region owns.
enum Act {
    static let countFit: UIAction = { context, _ in
        context.fits += 1
        return []
    }

    static let inspectClicked: UIAction = { context, event in
        context.inspected = event.clickedNode ?? context.inspected
        return []
    }

    static let inspectPanel: UIAction = { context, event in
        if case .panel(let node?) = event { context.inspected = node }
        return []
    }

    static let inspectFocused: UIAction = { context, _ in
        context.inspected = context.focused ?? context.inspected
        return []
    }

    static let inspectTarget: UIAction = { context, _ in
        context.inspected = context.focused ?? context.inspected
        return []
    }

    static let focusClicked: UIAction = { context, event in
        context.focused = event.clickedNode
        context.card = nil
        return []
    }

    static let clearFocus: UIAction = { context, _ in
        context.focused = nil
        context.card = nil
        return []
    }

    static let clearCard: UIAction = { context, _ in
        context.card = nil
        return []
    }

    static let focusCard: UIAction = { context, event in
        if case .card(let id) = event { context.card = id }
        return []
    }

    static let move: UIAction = { context, event in
        context.focused = moveTarget(context, event)
        context.card = nil
        return []
    }

    static let nextNeedingYou: UIAction = { context, _ in
        context.focused = context.map.nextNeedingYou(after: context.focused)
        context.card = nil
        return []
    }

    static let keepStep: UIAction = { context, event in
        if case .onboarding(let step?) = event { context.step = step }
        return []
    }

    static let endStep: UIAction = { context, _ in
        context.step = nil
        return []
    }

    /// ⇥ and ⇧⇥ follow the priority order. An arrow takes the nearest node that way.
    static func moveTarget(_ context: UIContext, _ event: UIEvent) -> NodeID? {
        let map = context.map
        switch event.keyName {
        case UIKeys.next: return map.step(from: context.focused, by: 1)
        case UIKeys.previous: return map.step(from: context.focused, by: -1)
        case UIKeys.left: return map.nearest(from: context.focused, toward: .left)
        case UIKeys.right: return map.nearest(from: context.focused, toward: .right)
        case UIKeys.up: return map.nearest(from: context.focused, toward: .up)
        case UIKeys.down: return map.nearest(from: context.focused, toward: .down)
        default: return nil
        }
    }
}
