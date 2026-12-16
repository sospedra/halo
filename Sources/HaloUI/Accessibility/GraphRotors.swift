import AppKit
import HaloKit

/// One stop of a rotor: a node, and the name the rotor reads for it.
struct RotorItem {
    let element: NodeElement
    let label: String
    /// A rotor that reads another name than the node's own, such as the project's.
    let custom: Bool
}

/// A VoiceOver rotor over the graph's nodes. It walks its items in order and stops at either end.
/// AppKit uses it on the main thread only.
final class GraphRotor: NSObject, NSAccessibilityCustomRotorItemSearchDelegate, @unchecked Sendable {
    let label: String
    private let items: @MainActor () -> [RotorItem]

    init(_ label: String, items: @escaping @MainActor () -> [RotorItem]) {
        self.label = label
        self.items = items
    }

    lazy var rotor = NSAccessibilityCustomRotor(label: label, itemSearchDelegate: self)

    func rotor(
        _ rotor: NSAccessibilityCustomRotor, resultFor search: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        nonisolated(unsafe) let search = search
        nonisolated(unsafe) var found: NSAccessibilityCustomRotor.ItemResult?
        MainActor.assumeIsolated { found = self.result(for: search) }
        return found
    }

    @MainActor func result(for search: NSAccessibilityCustomRotor.SearchParameters) -> NSAccessibilityCustomRotor.ItemResult? {
        let filter = search.filterString
        let all = items().filter { filter.isEmpty || $0.label.localizedCaseInsensitiveContains(filter) }
        let current = all.firstIndex { $0.element === search.currentItem?.targetElement as? NodeElement }
        guard let index = Self.step(from: current, count: all.count, forward: search.searchDirection == .next) else { return nil }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: all[index].element.protocolElement)
        if all[index].custom { result.customLabel = all[index].label }
        return result
    }

    /// The next index, the first one without a current item, or nil past either end.
    static func step(from current: Int?, count: Int, forward: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return forward ? 0 : count - 1 }
        let next = current + (forward ? 1 : -1)
        return (0..<count).contains(next) ? next : nil
    }
}

/// The three rotors of the graph: Needs you, Errors and Projects.
enum GraphRotors {
    @MainActor static func make(_ scene: GraphScene) -> [GraphRotor] {
        [
            GraphRotor("Needs you") { [weak scene] in scene.map { items($0, where: { _, look in look == .needsYou }) } ?? [] },
            GraphRotor("Errors") { [weak scene] in scene.map { items($0, where: failed) } ?? [] },
            GraphRotor("Projects") { [weak scene] in scene.map(projects) ?? [] },
        ]
    }

    static func failed(_ node: Node, _ look: NodeLook) -> Bool {
        node.flags.contains(.error) || look == .exitedFailed || look == .failing
    }

    @MainActor static func items(_ scene: GraphScene, where matches: (Node, NodeLook) -> Bool) -> [RotorItem] {
        scene.accessibility.elements(of: scene).compactMap { element in
            guard let node = scene.world.nodes[element.id], matches(node, scene.looks.look(of: node)) else { return nil }
            return RotorItem(element: element, label: element.speech.label, custom: false)
        }
    }

    /// One stop per project: its first node in focus order, read by the project's name.
    @MainActor static func projects(_ scene: GraphScene) -> [RotorItem] {
        var seen = Set<ProjectID>()
        let firsts = scene.accessibility.elements(of: scene).compactMap { element -> (ProjectID, NodeElement)? in
            guard let project = scene.world.nodes[element.id]?.project, seen.insert(project).inserted else { return nil }
            return (project, element)
        }
        return firsts.sorted { $0.0.raw < $1.0.raw }.map { RotorItem(element: $0.1, label: NodeSpeech.project($0.0), custom: true) }
    }
}
