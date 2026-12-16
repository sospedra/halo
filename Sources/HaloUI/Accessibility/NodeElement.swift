import AppKit
import HaloKit

/// One node of the graph as VoiceOver sees it: a button with the node's label, value and hint.
/// A press opens the inspector. A node with a pending request also offers Allow, Always allow and Deny.
/// AppKit and the graph use it on the main thread only.
public final class NodeElement: NSAccessibilityElement, @unchecked Sendable {
    public let id: NodeID
    private weak var scene: GraphScene?
    public private(set) var speech: NodeSpeech
    private var request: AskRow?

    @MainActor init(id: NodeID, scene: GraphScene, speech: NodeSpeech) {
        self.id = id
        self.scene = scene
        self.speech = speech
        super.init()
    }

    @MainActor func update(_ next: NodeSpeech, request: AskRow?) {
        speech = next
        self.request = request
    }

    override public func accessibilityRole() -> NSAccessibility.Role? { .button }
    override public func accessibilityRoleDescription() -> String? { speech.role }
    override public func accessibilityLabel() -> String? { speech.label }
    override public func accessibilityValue() -> Any? { speech.value }
    override public func accessibilityHelp() -> String? { speech.hint }
    override public func isAccessibilityElement() -> Bool { true }

    override public func accessibilityParent() -> Any? {
        let scene = scene
        nonisolated(unsafe) var parent: Any?
        MainActor.assumeIsolated { parent = scene?.view }
        return parent
    }

    override public func accessibilityFrame() -> NSRect {
        let (scene, id) = (scene, id)
        return MainActor.assumeIsolated { Self.screenFrame(scene, id) }
    }

    @MainActor private static func screenFrame(_ scene: GraphScene?, _ id: NodeID) -> NSRect {
        guard let scene, let view = scene.view, let rect = scene.accessibilityRect(of: id) else { return .zero }
        return NSAccessibility.screenRect(fromView: view, rect: rect)
    }

    override public func isAccessibilityFocused() -> Bool {
        let (scene, id) = (scene, id)
        return MainActor.assumeIsolated { scene?.focused == id }
    }

    override public func accessibilityPerformPress() -> Bool {
        let (scene, id) = (scene, id)
        return MainActor.assumeIsolated {
            guard let scene else { return false }
            scene.onSelect?(id)
            return true
        }
    }

    override public func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let (scene, request) = (scene, request)
        nonisolated(unsafe) var actions: [NSAccessibilityCustomAction]?
        MainActor.assumeIsolated {
            guard let request, let decide = scene?.accessibility.decide else { return }
            actions = RequestActions.actions(for: request, decide: decide)
        }
        return actions
    }

    /// The element as the element protocol, for a rotor's result. NSAccessibilityElement answers every
    /// method of that protocol, but Swift does not see the conformance, so the cast goes through Objective-C.
    var protocolElement: any NSAccessibilityElementProtocol {
        unsafeBitCast(self, to: (any NSAccessibilityElementProtocol).self)
    }
}

/// Allow, Always allow and Deny on a pending request. A risky request offers no Always allow, as its card does.
enum RequestActions {
    @MainActor static func actions(for row: AskRow, decide: @escaping @MainActor (PermissionID, Decision) -> Void) -> [NSAccessibilityCustomAction] {
        var choices: [(String, Decision)] = [("Allow", PermissionClicks.allow), ("Deny", PermissionClicks.deny)]
        if row.offersAlways { choices.insert(("Always allow", PermissionClicks.allowAlways), at: 1) }
        return choices.map { name, decision in
            NSAccessibilityCustomAction(name: name) {
                MainActor.assumeIsolated { decide(row.id, decision) }
                return true
            }
        }
    }
}
