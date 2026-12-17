import HaloKit
import SwiftUI

/// § Screens › History: a screen of its own under the window's chrome. It never shows the live graph.
/// At now, the old sessions, the event list and the timeline float over the sky. In a replay the graph as it
/// was fills the window behind them, and the camera fits it into the space they leave.
public struct HistoryScreen: View {
    let history: HistoryController
    let sky: SkyLook

    public init(history: HistoryController, sky: SkyLook = SkyLook()) {
        self.history = history
        self.sky = sky
    }

    public var body: some View {
        ZStack {
            SkyView(look: sky)
            if history.stage == .replay { GraphSurface(scene: history.scene) }
            GrainView(look: sky)
            HistoryChrome(history: history)
        }
    }
}

/// The chrome of the History screen. A picture of the screen renders it over the sky, or over the offscreen scene.
public struct HistoryChrome: View {
    let history: HistoryController

    public init(history: HistoryController) {
        self.history = history
    }

    public var body: some View {
        GeometryReader { proxy in
            let layout = HistoryLayout(size: proxy.size)
            ZStack(alignment: .topLeading) {
                Color.clear
                MomentCaption(history: history)
                    .offset(x: HistoryMetrics.captionOrigin.x, y: HistoryMetrics.captionOrigin.y)
                if history.stage == .sessions {
                    OldSessionList(history: history)
                        .frame(width: layout.stage.width, height: layout.stage.height)
                        .offset(x: layout.stage.minX, y: layout.stage.minY)
                }
                EventList(history: history)
                    .frame(width: layout.list.width, height: layout.list.height)
                    .offset(x: layout.list.minX, y: layout.list.minY)
                TimelinePanel(history: history)
                    .frame(width: layout.panel.width, height: layout.panel.height)
                    .offset(x: layout.panel.minX, y: layout.panel.minY)
            }
        }
    }
}

/// The inspector of History, on the trailing edge, while one is open: an old session with its transcript,
/// or in a replay the node as it was, which sends nothing. It has no card.
public struct HistoryInspector: View {
    let history: HistoryController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(history: HistoryController) {
        self.history = history
    }

    public var body: some View {
        if let inspector = history.shownInspector {
            InspectorPanel(controller: inspector)
                .padding(InspectorMetrics.margin)
                .transition(PanelEntrance.current(reduceMotion: reduceMotion).transition)
        }
    }
}

/// 14:32 · Tuesday 15 Dec · as it was. At now it ends in now.
struct MomentCaption: View {
    let history: HistoryController
    @Environment(\.haloTextSize) private var size

    var body: some View {
        let caption = history.caption
        (Text(caption.time).font(TextStyle.ui(TypeScale.body, .semibold).scaled(size).font).foregroundStyle(Tokens.Text.primary.ink)
            + Text(caption.rest).font(TextStyle.ui(TypeScale.body, .regular).scaled(size).font).foregroundStyle(Tokens.Text.secondary.ink))
            .accessibilityLabel(caption.time + caption.rest)
    }
}

extension HistoryRow.Tone {
    var color: Color {
        switch self {
        case .finish(let finish): (finish?.tones.light ?? Tokens.Text.secondary).color
        case .needsYou: Tokens.State.needsYou.color
        case .error: Tokens.State.error.color
        case .paper: Tokens.Node.paper.color
        }
    }
}

/// A small capsule button of the History chrome: a filter chip or a speed.
struct ChipButton: View {
    let title: String
    let selected: Bool
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .haloFont(.ui(TypeScale.caption, selected ? .semibold : .regular))
                .foregroundStyle((selected ? Tokens.Text.primary : Tokens.Text.secondary).ink)
                .padding(.horizontal, HistoryMetrics.chipPaddingX)
                .frame(height: HistoryMetrics.chipHeight)
                .background(Capsule().fill(Tokens.Text.primary.color.opacity(selected ? HistoryMetrics.selectedFill : HistoryMetrics.chipFill)))
                .hitArea()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension EnvironmentValues {
    /// Draws the History panels in the opaque glass tone, as Reduce Transparency does.
    /// ImageRenderer draws no Liquid Glass and none of its content, so a picture of the screen sets it.
    @Entry public var historyOpaqueGlass = false
}

/// The glass of the event list and the timeline panel.
struct PanelGlass: ViewModifier {
    @Environment(\.historyOpaqueGlass) private var opaque

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
        if opaque {
            content.background(shape.fill(Tokens.Glass.opaque.color).overlay(shape.strokeBorder(Tokens.hairline.color, lineWidth: Metrics.hairlineWidth)))
        } else {
            content.haloGlass(shape)
        }
    }
}
