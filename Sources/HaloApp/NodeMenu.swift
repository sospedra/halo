import AppKit
import HaloKit
import HaloUI

/// The right-click menu of a node (§ Screens › Graph). Mute is how a node or a project stops its notices.
@MainActor enum NodeMenu {
    static func show(for id: NodeID, event: NSEvent, shell: Shell) {
        guard let node = shell.model.world.nodes[id], let view = shell.scene.view else { return }
        let menu = NSMenu()
        for item in items(for: node, shell: shell) { menu.addItem(item) }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    static func items(for node: Node, shell: Shell) -> [NSMenuItem] {
        let muted = shell.model.world.muted
        let send = { (intent: Intent) in shell.send(intent) }
        var items = [
            MenuAction.item("Open") { shell.handle(.click(node.id)) },
            MenuAction.item("Reply") { shell.inspector.reply(node.id) },
            focusItem(for: node.id, in: shell.model.world) { send(.focusTerminal(node.id)) },
            MenuAction.item("Copy name") { copy(node.name) },
        ]
        if let path = node.facts.path { items.append(MenuAction.item("Copy path") { copy(path) }) }
        items.append(.separator())
        let nodeMuted = muted.contains(.node(node.id))
        let projectMuted = muted.contains(.project(node.project))
        items.append(MenuAction.item(nodeMuted ? "Unmute" : "Mute") { send(.mute(.node(node.id), !nodeMuted)) })
        items.append(MenuAction.item(projectMuted ? "Unmute project" : "Mute project") { send(.mute(.project(node.project), !projectMuted)) })
        return items
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// A menu item that runs a closure. The item keeps its action alive.
final class MenuAction: NSObject {
    private let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }

    @MainActor @objc func fire() { run() }

    @MainActor static func item(_ title: String, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}
