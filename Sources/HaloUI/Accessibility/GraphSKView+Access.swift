import AppKit
import HaloKit

/// The graph view as VoiceOver sees it: a group named Graph whose children are the nodes,
/// in focus order, with the rotors Needs you, Errors and Projects.
extension GraphSKView {
    private var graph: GraphScene? { scene as? GraphScene }

    override public func isAccessibilityElement() -> Bool { true }
    override public func accessibilityRole() -> NSAccessibility.Role? { .group }
    override public func accessibilityLabel() -> String? { "Graph" }

    override public func accessibilityChildren() -> [Any]? {
        guard let graph else { return [] }
        return graph.accessibility.elements(of: graph)
    }

    override public func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        guard let graph else { return [] }
        return graph.accessibility.rotors(of: graph)
    }

    /// AppKit asks on the main thread.
    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        nonisolated(unsafe) var found: Any?
        MainActor.assumeIsolated { found = node(atScreen: point) }
        return found
    }

    /// The element of the node under a point of the screen, or the graph itself.
    private func node(atScreen point: NSPoint) -> Any? {
        guard let graph, let window else { return self }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        guard let id = graph.node(at: graph.convertPoint(fromView: local)) else { return self }
        return graph.accessibility.element(of: id, in: graph) ?? self
    }
}
