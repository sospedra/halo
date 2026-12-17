import HaloKit
import SwiftUI
import Textual

/// How the table draws its rows: the width of its one column and the text size of the window.
struct RowLook: Equatable {
    var width: CGFloat = 0
    var textSize: CGFloat = 1
}

/// One transcript row at the width of the table: a person's turn, the agent's Markdown, thinking, a folded
/// tool call, a note, or a message from another session. It takes the height its words need at that width, also in
/// a slot that is shorter, and reports that height, so the table never gives it less.
struct TranscriptRow: View {
    let item: TranscriptItem
    let from: String?
    let look: RowLook
    var report: (CGFloat) -> Void = { _ in }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: report)
            .padding(.horizontal, InspectorMetrics.padding)
            .frame(width: look.width)
            .frame(maxHeight: .infinity, alignment: .top)
            .environment(\.haloTextSize, look.textSize)
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        switch ChatRowKind(item) {
        case .person: person
        case .reply: reply
        case .peer: peer
        case .tool: step(symbol: ActivityLog.symbol(item.tool?.verb ?? .other)) { call }
        case .thinking: step(symbol: InspectorStyle.thinkingSymbol) { thought }
        case .note: step(symbol: InspectorStyle.noteSymbol) { call }
        }
    }

    /// A tool call or a note on one line. A long path or command is cut in the middle, where it says the least.
    private var call: some View {
        Text(item.text).haloFont(InspectorStyle.mono).lineLimit(1).truncationMode(.middle)
    }

    private var thought: some View {
        Text(item.text).haloFont(InspectorStyle.caption).lineLimit(InspectorMetrics.thinkingLines)
    }

    private var person: some View {
        Text(item.text)
            .haloFont(InspectorStyle.body)
            .foregroundStyle(InspectorStyle.primary)
            .padding(InspectorMetrics.gap)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(InspectorStyle.fill))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var reply: some View {
        StructuredText(markdown: item.text)
            .haloFont(InspectorStyle.body)
            .foregroundStyle(InspectorStyle.primary)
            .textual.textSelection(.enabled)
    }

    private var peer: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.tightGap) {
            Text("From " + (from ?? "another session")).haloFont(InspectorStyle.captionStrong).foregroundStyle(InspectorStyle.secondary)
            StructuredText(markdown: item.text).haloFont(InspectorStyle.body).foregroundStyle(InspectorStyle.primary)
        }
        .padding(InspectorMetrics.gap)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).stroke(InspectorStyle.fill))
    }

    /// A step of the agent: its symbol, then its words.
    private func step(symbol: String, @ViewBuilder words: () -> some View) -> some View {
        Label(title: words) {
            Image(systemName: symbol).frame(width: InspectorMetrics.rowLine, height: InspectorMetrics.rowLine)
        }
        .foregroundStyle(InspectorStyle.secondary)
    }
}
