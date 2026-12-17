import HaloKit
import SwiftUI

/// The only chrome of the window: glass capsules over the sky (§ Screens › Toolbar).
/// Each control sends the key of its action, so the UI chart decides what it does.
/// History hides the usage capsule and the zoom buttons: its timeline takes the bottom of the window.
public struct Toolbar: View {
    let model: ShellModel
    /// The width the open inspector covers on the right, with its margins. The zoom buttons keep left of it.
    let inspector: CGFloat
    let key: @MainActor (String) -> Void

    public init(model: ShellModel, inspector: CGFloat = 0, key: @escaping @MainActor (String) -> Void) {
        self.model = model
        self.inspector = inspector
        self.key = key
    }

    public var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: ToolbarMetrics.spacing) {
                    TitleCapsule(inReplay: model.ui.isHistory && model.ui.time != .live, key: key)
                    Spacer(minLength: 0)
                    StatusCapsule(facts: model.facts, key: key)
                    SearchCapsule(key: key)
                }
                ViewSwitch(inHistory: model.ui.isHistory, key: key)
            }
            Spacer(minLength: 0)
            if !model.ui.isHistory { bottomRow }
        }
        .padding(ToolbarMetrics.margin)
    }

    /// The usage capsule on the left and the zoom buttons on the right, clear of the inspector.
    /// In a window too narrow for both in one row, the zoom buttons sit above the usage capsule.
    private var bottomRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: ToolbarMetrics.spacing) {
                UsageCapsuleView(world: model.world)
                Spacer(minLength: ToolbarMetrics.spacing)
                ZoomButtons(key: key)
            }
            VStack(alignment: .trailing, spacing: ToolbarMetrics.spacing) {
                ZoomButtons(key: key)
                HStack {
                    UsageCapsuleView(world: model.world)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.trailing, inspector)
    }
}

/// The app name after the traffic lights. In a replay of History, the Back to live pill (K8).
struct TitleCapsule: View {
    let inReplay: Bool
    let key: @MainActor (String) -> Void
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        HStack(spacing: ToolbarMetrics.spacing) {
            Text("Halo")
                .haloFont(.ui(TypeScale.title, .semibold))
                .foregroundStyle(Tokens.Text.primary.ink)
            if inReplay {
                Button { key(UIKeys.live) } label: {
                    Label("Back to live", systemImage: "dot.radiowaves.left.and.right")
                        .haloFont(.ui(TypeScale.body, .medium))
                        .padding(.horizontal, ToolbarMetrics.paddingX)
                        .frame(height: ToolbarMetrics.height)
                        .haloGlass(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Tokens.Text.primary.ink)
                .help(keyMap.tooltip(.live, title: "Back to live"))
            }
        }
        .padding(.leading, ToolbarMetrics.titleInset - ToolbarMetrics.margin)
    }
}

/// Graph and History as one segmented capsule (K20, K21).
struct ViewSwitch: View {
    let inHistory: Bool
    let key: @MainActor (String) -> Void
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        HStack(spacing: 0) {
            segment("Graph", selected: !inHistory, command: .graph)
            segment("History", selected: inHistory, command: .history)
        }
        .padding(ToolbarMetrics.segmentInset)
        .frame(height: ToolbarMetrics.height)
        .haloGlass(Capsule())
    }

    private func segment(_ title: String, selected: Bool, command: KeyCommand) -> some View {
        Button { key(command.name) } label: {
            Text(title)
                .haloFont(.ui(TypeScale.body, selected ? .semibold : .regular))
                .foregroundStyle((selected ? Tokens.Text.primary : Tokens.Text.secondary).ink)
                .padding(.horizontal, ToolbarMetrics.segmentPaddingX)
                .frame(maxHeight: .infinity)
                .background(Capsule().fill(Tokens.Text.primary.color.opacity(selected ? ToolbarMetrics.selectedFill : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(keyMap.tooltip(command))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Working, idle and needs-you sessions. A click on the needs-you count is K2.
struct StatusCapsule: View {
    let facts: WorldFacts
    let key: @MainActor (String) -> Void
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        HStack(spacing: ToolbarMetrics.paddingX) {
            count(facts.working, "working")
            count(facts.idle, "idle")
            if facts.needsYou > 0 {
                Button { key(UIKeys.needsYou) } label: {
                    HStack(spacing: ToolbarMetrics.dot) {
                        Circle().fill(Tokens.State.needsYou.color).frame(width: ToolbarMetrics.dot, height: ToolbarMetrics.dot)
                        Text("\(facts.needsYou) needs you").haloFont(.ui(TypeScale.body, .semibold))
                            .foregroundStyle(Tokens.State.needsYou.ink)
                    }
                    .foregroundStyle(Tokens.State.needsYou.color)
                    .hitArea()
                }
                .buttonStyle(.plain)
                .help(keyMap.tooltip(.needsYou))
            }
        }
        .padding(.horizontal, ToolbarMetrics.paddingX)
        .frame(height: ToolbarMetrics.height)
        .haloGlass(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sessions")
    }

    private func count(_ value: Int, _ label: String) -> some View {
        Text("\(value) \(label)")
            .haloFont(.ui(TypeScale.body, .regular))
            .foregroundStyle(Tokens.Text.secondary.ink)
    }
}

/// The search field. A click opens search, as ⌘K does (K1).
struct SearchCapsule: View {
    let key: @MainActor (String) -> Void
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        Button { key(UIKeys.search) } label: {
            HStack(spacing: ToolbarMetrics.iconGap) {
                Image(systemName: "magnifyingglass")
                Text("Search")
                Spacer(minLength: 0)
                Text(keyMap.label(.search)).haloFont(.ui(TypeScale.caption, .regular))
            }
            .haloFont(.ui(TypeScale.body, .regular))
            .foregroundStyle(Tokens.Text.tertiary.ink)
            .padding(.horizontal, ToolbarMetrics.paddingX)
            .frame(width: ToolbarMetrics.searchWidth, height: ToolbarMetrics.height)
            .haloGlass(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(keyMap.tooltip(.search))
        .accessibilityLabel("Search")
    }
}
