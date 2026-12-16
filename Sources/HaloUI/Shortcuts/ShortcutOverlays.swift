import HaloKit
import SwiftUI

/// What the overlays ask of the window. The app sets each one.
public struct OverlayActions {
    /// Closes the open overlay, as esc does.
    public var close: @MainActor () -> Void = {}
    /// Customize: Settings at the Shortcuts pane.
    public var customize: @MainActor () -> Void = {}
    /// A result of the search palette or the project filter.
    public var pick: @MainActor (PaletteItem) -> Void = { _ in }
    /// The project the filter shows now, or nil when it shows every project.
    public var filtered: @MainActor () -> ProjectID? = { nil }

    public init() {}
}

/// The overlays of chart 12 that this package draws: the shortcuts sheet (K22), search (K1) and the project
/// filter (K5). Chart 12 keeps one open at a time. A click beside an overlay closes it.
public struct ShortcutOverlays: View {
    let model: ShellModel
    let actions: OverlayActions

    public init(model: ShellModel, actions: OverlayActions) {
        self.model = model
        self.actions = actions
    }

    public var body: some View {
        switch model.ui.overlay {
        case .shortcuts:
            backdrop.overlay { ShortcutSheet(close: actions.close, customize: actions.customize) }
        case .search:
            backdrop.overlay(alignment: .top) { palette(.search) }
        case .filter:
            backdrop.overlay(alignment: .top) { palette(.filter) }
        default:
            EmptyView()
        }
    }

    private var backdrop: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { actions.close() }
            .accessibilityHidden(true)
    }

    private func palette(_ mode: SearchPalette.Mode) -> some View {
        SearchPalette(mode: mode, world: model.world, filtered: actions.filtered(), pick: actions.pick)
            .padding(.top, ShortcutMetrics.paletteTop)
    }
}
