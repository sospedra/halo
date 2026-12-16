#if DEBUG
import AppKit
import HaloKit
import HaloUI
import XCTest

/// The window without AppKit: chart 12, the inspector and the permission board behind one key router,
/// with Settings' copy of the settings table. It records what the router asks of the app.
@MainActor final class KeyBench {
    let world: World
    let hub: RecordingHub
    let model = ShellModel(looks: ShellLooks())
    let inspector: InspectorController
    let board: AskBoard
    let router: KeyRouter
    let store = SettingsStore()
    private(set) var sent: [Intent] = []
    private(set) var copied: [String] = []
    private(set) var history: [KeyCommand] = []
    private(set) var zooms: [CGFloat] = []
    private(set) var settingsOpened = 0
    private(set) var anyApp: [KeyCommand] = []

    init(_ name: String = "busy") throws {
        world = try Scenes.world(name)
        hub = RecordingHub(world)
        inspector = InspectorController(hub: hub, world: world)
        board = AskBoard(looks: ShellLooks(), world: world)
        router = KeyRouter(model: model, inspector: inspector, board: board)
        model.show(world)
        store.show(world)
        board.send = { [unowned self] in sent.append($0) }
        store.send = { [unowned self] in sent.append($0) }
        router.keyMap = { [unowned self] in store.keyMap }
        router.actions = actions()
        model.update(FocusMap.make(world, looks: ShellLooks(), points: Self.grid(world)))
    }

    private func actions() -> KeyActions {
        var actions = KeyActions()
        actions.copy = { [unowned self] in copied.append($0) }
        actions.settings = { [unowned self] in settingsOpened += 1 }
        actions.history = { [unowned self] in
            history.append($0)
            return true
        }
        actions.zoom = { [unowned self] in zooms.append($0) }
        actions.anyApp = { [unowned self] in anyApp.append($0) }
        return actions
    }

    /// Every node on a grid of five columns, in name order, so arrows have somewhere to go.
    static func grid(_ world: World) -> [NodeID: CGPoint] {
        let ids = world.nodes.values.sorted { $0.name < $1.name }.map(\.id)
        return Dictionary(uniqueKeysWithValues: ids.enumerated().map { index, id in
            (id, CGPoint(x: index % 5 * 100, y: index / 5 * 100))
        })
    }

    /// Presses a chord as the Keyboard table writes it, such as "⇧⌘C".
    @discardableResult
    func press(_ text: String, typing: Bool = false) -> KeyOutcome {
        guard let chord = KeyChord(text) else {
            XCTFail("no chord in \(text)")
            return .unused
        }
        return router.press(chord, typing: typing)
    }

    /// Focuses a node by name, with the inspector closed.
    @discardableResult
    func focus(_ name: String) throws -> NodeID {
        let id = try world.id(name)
        model.handle(.click(id))
        model.handle(.panel(nil))
        return id
    }

    func node(_ name: String) throws -> NodeID { try world.id(name) }
}

/// A key event as AppKit delivers it.
func keyEvent(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
    )
}
#endif
