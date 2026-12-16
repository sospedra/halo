import HaloKit
import SwiftUI

/// The events around the playhead, newest first, in glass at the top right. Five filters sit on top.
/// A click on a row moves the playhead to it.
struct EventList: View {
    let history: HistoryController

    var body: some View {
        let rows = history.rows
        VStack(alignment: .leading, spacing: HistoryMetrics.rowPadding) {
            HStack(spacing: HistoryMetrics.tightGap) {
                ForEach(HistoryFilter.allCases) { filter in
                    ChipButton(title: filter.title, selected: history.filter == filter) { history.choose(filter: filter) }
                }
            }
            Color.clear
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: HistoryMetrics.lineGap) {
                        if rows.isEmpty { EmptyRows(filter: history.filter) }
                        ForEach(rows) { row in
                            EventRow(row: row, clock: history.clock, current: row.id == rows.first?.id) { history.scrub(to: row.at) }
                        }
                    }
                }
                .clipped()
        }
        .padding(HistoryMetrics.gap)
        .modifier(PanelGlass())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Events")
    }
}

/// One event: its time, a dot in its tone, a title and one line of detail.
struct EventRow: View {
    let row: HistoryRow
    let clock: HistoryClock
    let current: Bool
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: HistoryMetrics.gap) {
                Text(clock.time(row.at))
                    .font(TextStyle.mono(TypeScale.caption, .regular).font)
                    .foregroundStyle(Tokens.Text.tertiary.color)
                Circle().fill(row.tone.color).frame(width: HistoryMetrics.rowDot, height: HistoryMetrics.rowDot)
                VStack(alignment: .leading, spacing: HistoryMetrics.lineGap) {
                    Text(row.title).font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.primary.color)
                    Text(row.detail).font(TextStyle.ui(TypeScale.body, .regular).font).foregroundStyle(Tokens.Text.secondary.color)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(HistoryMetrics.rowPadding)
            .background(
                RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                    .fill(Tokens.Text.primary.color.opacity(current ? HistoryMetrics.highlightFill : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(clock.time(row.at)), \(row.title), \(row.detail)")
    }
}

struct EmptyRows: View {
    let filter: HistoryFilter

    var body: some View {
        Text(filter == .all ? "Nothing happened before this moment." : "No \(filter.title.lowercased()) before this moment.")
            .font(TextStyle.ui(TypeScale.body, .regular).font)
            .foregroundStyle(Tokens.Text.secondary.color)
            .padding(HistoryMetrics.rowPadding)
    }
}
