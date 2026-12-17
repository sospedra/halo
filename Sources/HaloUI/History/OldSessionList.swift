import HaloKit
import SwiftUI

/// The old sessions, in glass, where the graph shows in a replay. A row resumes its session or opens its transcript.
struct OldSessionList: View {
    let history: HistoryController

    var body: some View {
        let sessions = history.sessions
        VStack(alignment: .leading, spacing: HistoryMetrics.tightGap) {
            SessionsHeader(count: sessions.count, notice: history.notice)
            GeometryReader { proxy in
                SessionRows(history: history, sessions: sessions)
                    .scrolls(CGFloat(sessions.count) * HistoryMetrics.sessionRow > proxy.size.height)
                    .frame(height: proxy.size.height, alignment: .top)
                    .clipped()
            }
        }
        .padding(HistoryMetrics.padding)
        .modifier(PanelGlass())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Old sessions")
    }
}

/// The title with the count, and the reason of a Resume the hub refused.
struct SessionsHeader: View {
    let count: Int
    let notice: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HistoryMetrics.gap) {
            Text("Old sessions").haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
            Text(notice ?? Self.summary(count))
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle((notice == nil ? Tokens.Text.secondary : Tokens.State.error).ink)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: HistoryMetrics.sessionHeader)
    }

    static func summary(_ count: Int) -> String {
        switch count {
        case 0: "None yet. A session that stops shows here."
        case 1: "1 session that stopped"
        default: "\(count) sessions that stopped, newest first"
        }
    }
}

struct SessionRows: View {
    let history: HistoryController
    let sessions: [OldSession]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(sessions) { session in
                OldSessionRow(
                    session: session, detail: session.detail(now: history.playhead),
                    resume: { history.resume(session.id) }, openTranscript: { history.openTranscript(session.id) }
                )
            }
        }
    }
}

/// One old session: a ring in its finish, its name over its project, then Open transcript and Resume.
struct OldSessionRow: View {
    let session: OldSession
    let detail: String
    let resume: @MainActor () -> Void
    let openTranscript: @MainActor () -> Void

    var body: some View {
        HStack(spacing: HistoryMetrics.gap) {
            Circle()
                .strokeBorder((session.finish?.tones.light ?? Tokens.State.idle).color, lineWidth: HistoryMetrics.ringWidth)
                .frame(width: HistoryMetrics.finishDot, height: HistoryMetrics.finishDot)
            VStack(alignment: .leading, spacing: HistoryMetrics.lineGap) {
                Text(session.name).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.primary.ink)
                Text(detail).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
            }
            .lineLimit(1)
            Spacer(minLength: HistoryMetrics.gap)
            ChipButton(title: "Open transcript", selected: false, action: openTranscript)
            ChipButton(title: session.isResuming ? "Resuming…" : "Resume", selected: true, action: resume)
                .disabled(session.isResuming)
        }
        .frame(height: HistoryMetrics.sessionRow)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(session.name)
    }
}
