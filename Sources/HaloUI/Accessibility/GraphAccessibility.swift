import AppKit
import HaloKit

/// The graph as VoiceOver and the display settings see it. The scene owns one.
/// It keeps an element per node, the three rotors, the announcements of new requests,
/// and the options that follow the Appearance settings and the macOS display settings.
@MainActor public final class GraphAccessibility {
    /// Answers a request from a node's Allow, Always allow or Deny action. The window points it at the hub.
    public var decide: (@MainActor (PermissionID, Decision) -> Void)?
    /// Reads a line aloud. By default it asks VoiceOver to announce it from the graph's window.
    public var announce: @MainActor (String) -> Void = { _ in }
    /// A live graph announces new requests. A replay of the past does not.
    public var announces = true

    private var elements: [NodeID: NodeElement] = [:]
    private var ordered: [NodeElement] = []
    /// The elements read the World again after it changes.
    private var stale = true
    private var rotors: [GraphRotor] = []
    private var observer: (any NSObjectProtocol)?

    public init() {}

    // MARK: - The World

    /// Follows a new World: the Appearance settings it holds, and the requests that just started.
    func worldChanged(_ scene: GraphScene, from previous: World) {
        stale = true
        let options = scene.options.applying(scene.world.settings)
        if options != scene.options { scene.options = options }
        guard announces, previous.at != .distantPast else { return }
        let looks = scene.looks as? any AskLookSource ?? ShellLooks()
        for line in Announcements.new(from: previous, to: scene.world, looks: looks) { announce(line) }
    }

    /// The requests that wait before a patch that brings requests, or nil when it brings none.
    func waiting(_ scene: GraphScene, before patch: WorldPatch) -> Set<PermissionID>? {
        guard announces, !patch.permissions.isEmpty, scene.world.at != .distantPast else { return nil }
        return Set(Asks.pending(scene.world, looks(of: scene)).map(\.id))
    }

    /// Follows one patch: the Appearance settings it changed, and the requests it started.
    func patched(_ scene: GraphScene, _ patch: WorldPatch, waiting: Set<PermissionID>?) {
        stale = true
        if !patch.settings.isEmpty {
            let options = scene.options.applying(scene.world.settings)
            if options != scene.options { scene.options = options }
        }
        guard let waiting else { return }
        for row in Asks.pending(scene.world, looks(of: scene)) where !waiting.contains(row.id) { announce(Announcements.text(row)) }
    }

    private func looks(of scene: GraphScene) -> any AskLookSource { scene.looks as? any AskLookSource ?? ShellLooks() }

    // MARK: - The display settings

    /// Takes the macOS display settings now, and again each time one changes, with no restart.
    public func followSystem(_ scene: GraphScene, read: @escaping @MainActor () -> SystemDisplay = SystemDisplay.current) {
        scene.options = scene.options.following(read())
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak scene] _ in
            MainActor.assumeIsolated {
                guard let scene else { return }
                scene.options = scene.options.following(read())
            }
        }
    }

    /// A window shows the scene: the graph follows the display settings of this Mac, and announcements go to the window.
    func hosted(_ scene: GraphScene) {
        if observer == nil { followSystem(scene) }
        announce = { [weak scene] line in
            guard let scene, let element = scene.view?.window ?? scene.view else { return }
            Announcements.post(line, from: element)
        }
    }

    // MARK: - Elements

    /// One element per node on the graph, in focus order: needs you, errors, working, then the rest.
    public func elements(of scene: GraphScene) -> [NodeElement] {
        if stale { rebuild(scene) }
        return ordered
    }

    private func rebuild(_ scene: GraphScene) {
        let world = scene.world
        let context = SpeechContext(world, looks: scene.looks)
        let requests = Dictionary(Asks.pending(world, scene.looks as? any AskLookSource ?? ShellLooks()).map { ($0.node, $0) }) { _, newest in newest }
        let ids = FocusMap.make(world, looks: scene.looks, points: [:]).order.filter { scene.drawing(of: $0)?.isGone == false }
        ordered = ids.compactMap { id in
            guard let node = world.nodes[id] else { return nil }
            let speech = NodeSpeech.make(node, in: context)
            let element = elements[id] ?? NodeElement(id: id, scene: scene, speech: speech)
            element.update(speech, request: requests[id])
            return element
        }
        elements = Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, $0) })
        stale = false
    }

    /// The element of one node, such as the focused one.
    public func element(of id: NodeID, in scene: GraphScene) -> NodeElement? {
        if stale { rebuild(scene) }
        return elements[id]
    }

    /// Needs you, Errors and Projects.
    public func rotors(of scene: GraphScene) -> [NSAccessibilityCustomRotor] {
        if rotors.isEmpty { rotors = GraphRotors.make(scene) }
        return rotors.map(\.rotor)
    }

    /// Keyboard focus moved: VoiceOver follows it to the focused node.
    func focusChanged(_ scene: GraphScene) {
        guard scene.view?.window != nil, let id = scene.focused, let element = element(of: id, in: scene) else { return }
        NSAccessibility.post(element: element, notification: .focusedUIElementChanged)
    }
}
