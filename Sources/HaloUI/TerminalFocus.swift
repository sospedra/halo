import HaloKit
import SwiftUI

/// Whether Focus terminal can run for a session. A session with no terminal, such as a background session,
/// keeps the control, disabled, with a short reason.
public enum TerminalFocus {
    public static let title = "Focus terminal"
    public static let noTerminal = "This session has no terminal window"

    /// Nil when Halo knows the terminal of the session. Else the reason the control shows.
    public static func blocked(_ node: NodeID, in world: World) -> String? {
        world.nodes[node]?.facts.terminal == nil ? noTerminal : nil
    }
}

extension View {
    /// A Focus terminal control: disabled, with the reason as its tooltip, while the session has no terminal.
    /// With no node the control stays as it is.
    @ViewBuilder
    public func terminalFocus(_ node: NodeID?, in world: World) -> some View {
        if let reason = node.flatMap({ TerminalFocus.blocked($0, in: world) }) {
            disabled(true).help(reason)
        } else {
            self
        }
    }
}

extension InspectorAction {
    /// The session whose terminal the action brings to the front.
    public var terminal: NodeID? {
        if case .focusTerminal(let node) = self { node } else { nil }
    }
}
