import HaloKit
import SwiftUI

/// The glass timeline panel along the bottom: the header with play, speeds, range and counts, then the lanes.
struct TimelinePanel: View {
    let history: HistoryController

    var body: some View {
        VStack(alignment: .leading, spacing: HistoryMetrics.gap) {
            TimelineHeader(history: history)
            LaneBoard(history: history)
        }
        .padding(HistoryMetrics.padding)
        .modifier(PanelGlass())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline")
    }
}

/// Play, the speeds 1, 8 and 60 times, the range, and the counts of the range.
struct TimelineHeader: View {
    let history: HistoryController
    @State private var choosing = false

    var body: some View {
        HStack(spacing: HistoryMetrics.gap) {
            PlayButton(playing: history.time == .playing) { history.playOrPause() }
            SpeedPicker(speed: history.speed) { history.choose(speed: $0) }
            Button { choosing = true } label: {
                Text(history.rangeTitle)
                    .font(TextStyle.ui(TypeScale.body, .semibold).font)
                    .foregroundStyle(Tokens.Text.primary.color)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Choose the range")
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                Choices(options: HistoryRange.allCases, selected: history.range, title: \.title) {
                    history.choose(range: $0)
                    choosing = false
                }
            }
            Text(history.tape.counts.text)
                .font(TextStyle.ui(TypeScale.body, .regular).font)
                .foregroundStyle(Tokens.Text.secondary.color)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

/// Play or pause (K24).
struct PlayButton: View {
    let playing: Bool
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(TextStyle.ui(TypeScale.caption, .semibold).font)
                .foregroundStyle(Tokens.Text.primary.color)
                .frame(width: HistoryMetrics.playButton, height: HistoryMetrics.playButton)
                .background(Circle().fill(Tokens.Text.primary.color.opacity(HistoryMetrics.buttonFill)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "Pause" : "Play")
    }
}

/// The speeds 1, 8 and 60 times, as one track (K27).
struct SpeedPicker: View {
    let speed: Double
    let choose: @MainActor (Double) -> Void

    var body: some View {
        HStack(spacing: HistoryMetrics.lineGap) {
            ForEach(HistoryMetrics.speeds, id: \.self) { value in
                ChipButton(title: "\(Int(value))×", selected: value == speed) { choose(value) }
            }
        }
        .padding(HistoryMetrics.speedInset)
        .background(Capsule().fill(Tokens.Text.primary.color.opacity(HistoryMetrics.trackFill)))
    }
}

/// A short list of choices in a popover, the chosen one with a check.
struct Choices<Option: Hashable>: View {
    let options: [Option]
    let selected: Option
    let title: KeyPath<Option, String>
    let choose: @MainActor (Option) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(options, id: \.self) { option in
                Button { choose(option) } label: {
                    HStack(spacing: HistoryMetrics.tightGap) {
                        Image(systemName: "checkmark").opacity(option == selected ? 1 : 0)
                        Text(option[keyPath: title])
                    }
                    .font(TextStyle.ui(TypeScale.body, .regular).font)
                    .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, HistoryMetrics.gap)
                        .frame(height: HistoryMetrics.chipHeight + HistoryMetrics.tightGap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(HistoryMetrics.tightGap)
        .fixedSize()
    }
}
