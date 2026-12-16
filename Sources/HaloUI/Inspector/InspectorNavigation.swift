import Foundation
import HaloKit

/// The view state of the panel: whether it shows, the nodes inspected in this window for back and forward,
/// and the tab chosen on each node. It holds no domain fact.
public struct InspectorNavigation: Sendable, Equatable {
    public private(set) var history: [NodeID] = []
    public private(set) var position: Int?
    public private(set) var isOpen = false
    private var tabs: [NodeID: InspectorTab] = [:]

    public init() {}

    public var current: NodeID? { position.map { history[$0] } }
    public var canGoBack: Bool { (position ?? 0) > 0 }
    public var canGoForward: Bool { position.map { $0 < history.count - 1 } ?? false }

    /// Shows a node. A new node drops the forward history.
    public mutating func visit(_ node: NodeID) {
        isOpen = true
        guard node != current else { return }
        let kept = position.map { Array(history[...$0]) } ?? []
        history = kept + [node]
        position = history.count - 1
    }

    public mutating func back() {
        guard canGoBack, let position else { return }
        self.position = position - 1
    }

    public mutating func forward() {
        guard canGoForward, let position else { return }
        self.position = position + 1
    }

    public mutating func close() { isOpen = false }

    /// Shows the last node again. False when there is none.
    @discardableResult
    public mutating func reopen() -> Bool {
        guard current != nil else { return false }
        isOpen = true
        return true
    }

    /// The tab of a node: the one chosen on it, else the first tab of its kind.
    public func tab(of node: NodeID, kind: NodeKind) -> InspectorTab {
        let allowed = InspectorTab.tabs(for: kind)
        if let chosen = tabs[node], allowed.contains(chosen) { return chosen }
        return allowed[0]
    }

    public mutating func select(_ tab: InspectorTab, on node: NodeID) {
        tabs[node] = tab
    }

    /// Drops a node the World removed.
    public mutating func forget(_ node: NodeID) {
        guard history.contains(node) else { return }
        let keptCurrent = current == node ? nil : current
        history.removeAll { $0 == node }
        tabs[node] = nil
        position = keptCurrent.flatMap { history.firstIndex(of: $0) } ?? (history.isEmpty ? nil : history.count - 1)
        if keptCurrent == nil { isOpen = false }
    }
}
