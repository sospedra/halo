import HaloKit
import SwiftUI

/// The four camera moves of the zoom buttons at the bottom right of the graph.
public enum ZoomControl: String, CaseIterable, Identifiable, Sendable {
    case fit, actualSize, zoomIn, zoomOut

    public var id: String { rawValue }

    /// What the button does, for its tooltip and for VoiceOver.
    public var title: String {
        switch self {
        case .fit: "Zoom to fit"
        case .actualSize: "Actual size"
        case .zoomIn: "Zoom in"
        case .zoomOut: "Zoom out"
        }
    }

    /// The SF Symbol of the button.
    public var symbol: String {
        switch self {
        case .fit: "arrow.up.left.and.arrow.down.right"
        case .actualSize: "1.magnifyingglass"
        case .zoomIn: "plus.magnifyingglass"
        case .zoomOut: "minus.magnifyingglass"
        }
    }

    /// The command with a key that does the same. Actual size has none.
    public var command: KeyCommand? {
        switch self {
        case .fit: .fit
        case .zoomIn: .zoomIn
        case .zoomOut: .zoomOut
        case .actualSize: nil
        }
    }

    /// The name the button sends: its command's, so the UI chart hears it as it hears the key, or its own.
    public var key: String { command?.name ?? rawValue }

    /// The control a toolbar key names, when it is one with no command of its own.
    public static func named(_ key: String) -> ZoomControl? {
        allCases.first { $0.command == nil && $0.rawValue == key }
    }

    /// Moves the camera of a scene as the button asks: the same moves as ⌘0, ⌘+ and ⌘−, and zoom 1.
    @MainActor public func perform(on scene: GraphScene, clearOf chrome: GraphChrome = GraphChrome()) {
        switch self {
        case .fit: scene.fit(clearOf: chrome)
        case .actualSize: scene.actualSize()
        case .zoomIn: scene.zoom(by: ShortcutMetrics.zoomStep, at: scene.pose.center)
        case .zoomOut: scene.zoom(by: 1 / ShortcutMetrics.zoomStep, at: scene.pose.center)
        }
    }
}

/// Zoom to fit, Actual size, Zoom in and Zoom out, as one glass capsule of icons.
struct ZoomButtons: View {
    let key: @MainActor (String) -> Void
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ZoomControl.allCases) { control in
                Button { key(control.key) } label: {
                    Image(systemName: control.symbol)
                        .haloFont(.ui(TypeScale.body, .medium))
                        .foregroundStyle(Tokens.Text.secondary.ink)
                        .frame(width: ToolbarMetrics.height, height: ToolbarMetrics.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tooltip(control))
                .accessibilityLabel(control.title)
            }
        }
        .padding(.horizontal, ToolbarMetrics.segmentInset)
        .haloGlass(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
    }

    private func tooltip(_ control: ZoomControl) -> String {
        control.command.map { keyMap.tooltip($0, title: control.title) } ?? control.title
    }
}
