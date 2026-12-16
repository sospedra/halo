import HaloKit
import SwiftUI

/// The only chrome of the window: glass capsules over the sky (§ Screens › Toolbar).
/// Each control sends the key of its action, so the UI chart decides what it does.
public struct Toolbar: View {
    let model: ShellModel
    let key: @MainActor (String) -> Void

    public init(model: ShellModel, key: @escaping @MainActor (String) -> Void) {
        self.model = model
        self.key = key
    }

    public var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: ToolbarMetrics.spacing) {
                    TitleCapsule(inHistory: model.ui.isHistory, key: key)
                    Spacer(minLength: 0)
                    StatusCapsule(facts: model.facts, key: key)
                    SearchCapsule(key: key)
                }
                ViewSwitch(inHistory: model.ui.isHistory, key: key)
            }
            Spacer(minLength: 0)
            HStack {
                UsageCapsuleView(world: model.world)
                Spacer(minLength: 0)
            }
        }
        .padding(ToolbarMetrics.margin)
    }
}

/// The app name after the traffic lights. In History, the Back to live pill (K8).
struct TitleCapsule: View {
    let inHistory: Bool
    let key: @MainActor (String) -> Void
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        HStack(spacing: ToolbarMetrics.spacing) {
            Text("Halo")
                .font(TextStyle.ui(TypeScale.title, .semibold).font)
                .foregroundStyle(Tokens.Text.primary.color)
            if inHistory {
                Button { key(UIKeys.live) } label: {
                    Label("Back to live", systemImage: "dot.radiowaves.left.and.right")
                        .font(TextStyle.ui(TypeScale.body, .medium).font)
                        .padding(.horizontal, ToolbarMetrics.paddingX)
                        .frame(height: ToolbarMetrics.height)
                        .haloGlass(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Tokens.Text.primary.color)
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
                .font(TextStyle.ui(TypeScale.body, selected ? .semibold : .regular).font)
                .foregroundStyle((selected ? Tokens.Text.primary : Tokens.Text.secondary).color)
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
                        Text("\(facts.needsYou) needs you").font(TextStyle.ui(TypeScale.body, .semibold).font)
                    }
                    .foregroundStyle(Tokens.State.needsYou.color)
                }
                .buttonStyle(.plain)
                .help(keyMap.tooltip(.needsYou))
            }
        }
        .padding(.horizontal, ToolbarMetrics.paddingX)
        .frame(height: ToolbarMetrics.height)
        .haloGlass(Capsule())
        .accessibilityElement(children: .combine)
    }

    private func count(_ value: Int, _ label: String) -> some View {
        Text("\(value) \(label)")
            .font(TextStyle.ui(TypeScale.body, .regular).font)
            .foregroundStyle(Tokens.Text.secondary.color)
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
                Text(keyMap.label(.search)).font(TextStyle.ui(TypeScale.caption, .regular).font)
            }
            .font(TextStyle.ui(TypeScale.body, .regular).font)
            .foregroundStyle(Tokens.Text.tertiary.color)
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
