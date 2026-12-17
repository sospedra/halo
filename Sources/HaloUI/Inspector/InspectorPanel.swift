import HaloKit
import SwiftUI

/// § Screens › Inspector: one panel for every kind of node. It opens from the right at 420 pt and resizes from
/// 360 to 640 pt. `cards` is the slot under the header where WP-2B pins pending permission and question cards.
public struct InspectorPanel<Cards: View>: View {
    @Bindable var controller: InspectorController
    let cards: (NodeID) -> Cards

    public init(controller: InspectorController, @ViewBuilder cards: @escaping (NodeID) -> Cards) {
        self.controller = controller
        self.cards = cards
    }

    public var body: some View {
        if controller.isOpen, let page = controller.page, let tab = controller.tab {
            HStack(spacing: 0) {
                ResizeEdge(controller: controller)
                VStack(alignment: .leading, spacing: 0) {
                    InspectorHeader(page: page, controller: controller)
                    cards(page.node)
                    SummaryStrip(items: page.summary)
                    TabBar(tabs: page.tabs, badges: page.badges, selected: tab, select: controller.select)
                    Rectangle().fill(InspectorStyle.fill).frame(height: Metrics.hairlineWidth)
                    TabContent(page: page, tab: tab, controller: controller)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    InspectorFooter(page: page, controller: controller)
                }
                .frame(width: controller.width)
                .frame(maxHeight: .infinity)
                .haloGlass(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Inspector, \(page.name)")
            .onExitCommand { controller.composing ? controller.setComposing(false) : controller.close() }
        }
    }
}

extension InspectorPanel where Cards == EmptyView {
    public init(controller: InspectorController) {
        self.init(controller: controller) { _ in EmptyView() }
    }
}

/// The leading edge of the panel. A drag changes the width.
struct ResizeEdge: View {
    let controller: InspectorController
    @State private var start: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: InspectorMetrics.resizeHandle)
            .contentShape(Rectangle())
            .onHover { inside in inside ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        let from = start ?? controller.width
                        start = from
                        controller.resize(to: from - drag.translation.width)
                    }
                    .onEnded { _ in start = nil }
            )
            .accessibilityHidden(true)
    }
}

/// The breadcrumb, back and forward, close, then the glyph, the name (click to rename) and the status line.
struct InspectorHeader: View {
    let page: InspectorPage
    let controller: InspectorController
    @State private var renaming = false
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            HStack(spacing: InspectorMetrics.tightGap) {
                crumbs
                Spacer(minLength: InspectorMetrics.gap)
                headerButton("chevron.left", "Back", enabled: controller.navigation.canGoBack, controller.goBack)
                headerButton("chevron.right", "Forward", enabled: controller.navigation.canGoForward, controller.goForward)
                headerButton("xmark", "Close", enabled: true, controller.close)
            }
            HStack(alignment: .top, spacing: InspectorMetrics.gap) {
                Image(systemName: InspectorStyle.glyph(page.kind))
                    .haloFont(InspectorStyle.headline)
                    .foregroundStyle(InspectorStyle.finish(page.node, in: controller.world))
                    .frame(width: InspectorMetrics.glyph, height: InspectorMetrics.glyph)
                VStack(alignment: .leading, spacing: InspectorMetrics.tightGap) {
                    name
                    Text(page.status)
                        .haloFont(InspectorStyle.body)
                        .foregroundStyle((page.look == .needsYou ? Tokens.State.needsYou : Tokens.Text.secondary).ink)
                        .lineLimit(2)
                }
            }
        }
        .padding(InspectorMetrics.padding)
        .onChange(of: page.node) { renaming = false }
    }

    private var crumbs: some View {
        HStack(spacing: InspectorMetrics.tightGap) {
            ForEach(Array(page.crumbs.enumerated()), id: \.offset) { index, crumb in
                if index > 0 { Text("›").foregroundStyle(InspectorStyle.tertiary) }
                Button { crumb.node.map { controller.open($0) } } label: { Text(crumb.title).hitArea() }
                    .buttonStyle(.plain)
                    .disabled(crumb.node == nil || crumb.node == page.node)
                    .foregroundStyle(index == page.crumbs.count - 1 ? InspectorStyle.primary : InspectorStyle.secondary)
            }
        }
        .haloFont(InspectorStyle.caption)
        .lineLimit(1)
    }

    @ViewBuilder private var name: some View {
        if renaming {
            TextField("Name", text: $draft)
                .textFieldStyle(.plain)
                .haloFont(InspectorStyle.title)
                .onSubmit {
                    controller.rename(draft)
                    renaming = false
                }
                .onExitCommand { renaming = false }
        } else {
            Button {
                draft = page.name
                renaming = true
            } label: {
                Text(page.name).haloFont(InspectorStyle.title).foregroundStyle(InspectorStyle.primary).lineLimit(1)
                    .frame(minHeight: Metrics.hitArea, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to rename")
        }
    }

    private func headerButton(_ symbol: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .haloFont(InspectorStyle.captionStrong)
                .frame(width: InspectorMetrics.button, height: InspectorMetrics.button)
                .background(Circle().fill(InspectorStyle.fill))
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? InspectorStyle.primary : InspectorStyle.tertiary)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// The readings of the node, each a label over its value. Context draws as a bar.
struct SummaryStrip: View {
    let items: [SummaryItem]

    var body: some View {
        if !items.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: InspectorMetrics.summaryColumn), alignment: .leading)],
                      alignment: .leading, spacing: InspectorMetrics.gap) {
                ForEach(items, id: \.label) { item in
                    VStack(alignment: .leading, spacing: InspectorMetrics.tightGap) {
                        Text(item.label).haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.tertiary)
                        Text(item.value)
                            .haloFont(item.mono ? InspectorStyle.mono : InspectorStyle.body)
                            .foregroundStyle(InspectorStyle.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let meter = item.meter { Meter(value: meter) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, InspectorMetrics.padding)
            .padding(.bottom, InspectorMetrics.gap)
        }
    }
}

/// The context bar.
struct Meter: View {
    let value: Double

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(InspectorStyle.fill)
                Capsule().fill(InspectorStyle.accent).frame(width: box.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: InspectorMetrics.meterHeight)
    }
}

/// The tabs of the kind. The chosen one sits on a filled capsule.
struct TabBar: View {
    let tabs: [InspectorTab]
    var badges: [InspectorTab: String] = [:]
    let selected: InspectorTab
    let select: (InspectorTab) -> Void

    var body: some View {
        HStack(spacing: InspectorMetrics.tightGap) {
            ForEach(tabs, id: \.self) { tab in
                Button { select(tab) } label: {
                    HStack(spacing: InspectorMetrics.tightGap) {
                        Text(tab.title)
                        if let badge = badges[tab] { Text(badge).haloFont(InspectorStyle.mono).foregroundStyle(InspectorStyle.tertiary) }
                    }
                        .haloFont(tab == selected ? InspectorStyle.bodyStrong : InspectorStyle.body)
                        .foregroundStyle(tab == selected ? InspectorStyle.primary : InspectorStyle.secondary)
                        .padding(.horizontal, InspectorMetrics.gap + InspectorMetrics.tightGap)
                        .frame(minHeight: Metrics.hitArea)
                        .background(Capsule().fill(tab == selected ? InspectorStyle.fill : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == selected ? .isSelected : [])
            }
        }
        .padding(InspectorMetrics.tightGap)
        .background(Capsule().fill(InspectorStyle.fill))
        .padding(.horizontal, InspectorMetrics.padding)
        .padding(.bottom, InspectorMetrics.gap)
    }
}

/// Used by, up to three actions, and the key hints.
struct InspectorFooter: View {
    let page: InspectorPage
    let controller: InspectorController
    @Environment(\.keyMap) private var keyMap

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            Rectangle().fill(InspectorStyle.fill).frame(height: Metrics.hairlineWidth)
            if !page.usedBy.isEmpty { usedBy }
            if !page.actions.isEmpty { actions }
            hints
        }
        .padding([.horizontal, .bottom], InspectorMetrics.padding)
    }

    private var usedBy: some View {
        HStack(spacing: InspectorMetrics.gap) {
            Text("Used by").haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.tertiary)
            HStack(spacing: InspectorMetrics.tightGap) {
                    ForEach(page.usedBy.prefix(InspectorMetrics.usedByChips), id: \.node) { chip in
                        Button { controller.open(chip.node) } label: {
                            HStack(spacing: InspectorMetrics.tightGap) {
                                Circle().fill(InspectorStyle.finish(chip.node, in: controller.world))
                                    .frame(width: InspectorMetrics.gap, height: InspectorMetrics.gap)
                                Text(chip.title).haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.primary).lineLimit(1)
                            }
                            .padding(.horizontal, InspectorMetrics.gap)
                            .padding(.vertical, InspectorMetrics.tightGap)
                            .background(Capsule().fill(InspectorStyle.fill))
                        }
                        .buttonStyle(.plain)
                    }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: InspectorMetrics.gap) {
            ForEach(page.actions, id: \.self) { action in
                let primary = action == page.primary
                Button { controller.perform(action) } label: {
                    Text(action.title)
                        .haloFont(InspectorStyle.bodyStrong)
                        .foregroundStyle(InspectorStyle.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: !primary, vertical: false)
                        .frame(maxWidth: primary ? .infinity : nil)
                        .padding(.horizontal, InspectorMetrics.gap + InspectorMetrics.tightGap)
                        .padding(.vertical, InspectorMetrics.gap)
                        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                            .fill(primary ? InspectorStyle.accent : InspectorStyle.fill))
                }
                .buttonStyle(.plain)
                .help(action.command.map { keyMap.tooltip($0, title: action.title) } ?? action.title)
                .terminalFocus(action.terminal, in: controller.world)
            }
        }
    }

    private var hints: some View {
        HStack(spacing: InspectorMetrics.gap) {
            ForEach(KeyHint.footer, id: \.self) { hint in
                HStack(spacing: InspectorMetrics.tightGap) {
                    KeyCap(key: hint.key(in: keyMap))
                    Text(hint.title).haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.tertiary)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
