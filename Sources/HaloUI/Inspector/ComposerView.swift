import HaloKit
import SwiftUI

/// The Chat tab's composer (§ Chat and references). ↩ sends and ⇧↩ adds a line. While the @ typeahead shows,
/// ↩ picks its first row.
struct ComposerView: View {
    let node: NodeID
    let controller: InspectorController
    @FocusState private var focused: Bool

    private var composer: Composer { controller.composer(of: node) }
    private var candidates: [MentionCandidate] { composer.candidates(in: controller.world) }
    private var dormant: Bool { controller.page?.look == .dormant }

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.gap) {
            if !candidates.isEmpty { Typeahead(candidates: candidates, now: controller.world.at, pick: controller.pick) }
            field
            ForEach(composer.footer(in: controller.world), id: \.self) { line in
                Text(line).haloFont(InspectorStyle.mono).foregroundStyle(InspectorStyle.tertiary).lineLimit(1).truncationMode(.middle)
            }
            if composer.showsSlashHint { slashHint }
            if dormant { hint("This session is dormant. ↩ resumes it with your message.") }
            if let notice = controller.notice { hint(notice, tone: Tokens.State.error) }
        }
        .padding(InspectorMetrics.padding)
        .onAppear { focused = controller.composing }
        .onChange(of: controller.composing) { _, on in focused = on }
        .onChange(of: focused) { _, on in controller.setComposing(on) }
    }

    private var field: some View {
        TextField(dormant ? "Resume with a message" : "Message", text: Binding(get: { composer.text }, set: controller.edit), axis: .vertical)
            .textFieldStyle(.plain)
            .haloFont(InspectorStyle.body)
            .foregroundStyle(InspectorStyle.primary)
            .lineLimit(1...InspectorMetrics.composerLines)
            .focused($focused)
            .padding(InspectorMetrics.gap)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(InspectorStyle.fill))
            .onKeyPress(.return, phases: .down) { press in
                guard !press.modifiers.contains(.shift) else { return .ignored }
                guard !press.modifiers.contains(.command) else { return .ignored }
                if let first = candidates.first { controller.pick(first) } else { controller.send() }
                return .handled
            }
            .accessibilityLabel("Message to \(controller.page?.name ?? "the session")")
    }

    private var slashHint: some View {
        HStack(spacing: InspectorMetrics.gap) {
            Text("A slash command does not run through chat.").haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.secondary)
            Button("Focus terminal") { controller.send(.focusTerminal(node)) }
                .buttonStyle(.link)
                .haloFont(InspectorStyle.caption)
                .terminalFocus(node, in: controller.world)
        }
    }

    private func hint(_ text: String, tone: Tone = Tokens.Text.secondary) -> some View {
        Text(text).haloFont(InspectorStyle.caption).foregroundStyle(tone.ink)
    }
}

/// The @ typeahead: name, project, state symbol and last activity of each session and artifact.
struct Typeahead: View {
    let candidates: [MentionCandidate]
    let now: Date
    let pick: (MentionCandidate) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(candidates) { candidate in
                Button { pick(candidate) } label: { row(candidate) }
                    .buttonStyle(.plain)
            }
        }
        .padding(InspectorMetrics.tightGap)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(InspectorStyle.fill))
        .accessibilityLabel("Sessions and files to reference")
    }

    private func row(_ candidate: MentionCandidate) -> some View {
        HStack(spacing: InspectorMetrics.gap) {
            Image(systemName: candidate.kind == .artifact ? InspectorStyle.glyph(.artifact) : InspectorStyle.symbol(candidate.look))
                .foregroundStyle(InspectorStyle.tone(candidate.look))
            Text(candidate.name).haloFont(InspectorStyle.bodyStrong).foregroundStyle(InspectorStyle.primary)
            Text(candidate.project).haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.secondary)
            Spacer(minLength: InspectorMetrics.gap)
            Text(PageText.ago(candidate.lastActivity, now)).haloFont(InspectorStyle.mono).foregroundStyle(InspectorStyle.tertiary)
        }
        .padding(.horizontal, InspectorMetrics.gap)
        .padding(.vertical, InspectorMetrics.tightGap)
        .contentShape(Rectangle())
    }
}

/// The messages this window sent that the transcript has not shown yet. A refused one shows its reason,
/// Retry and Focus terminal (chart 11).
struct SendBubbles: View {
    let node: NodeID
    let controller: InspectorController

    var body: some View {
        VStack(alignment: .trailing, spacing: InspectorMetrics.tightGap) {
            ForEach(controller.pendingSends(of: node)) { send in
                if let message = controller.sent[send.hash], !shown(message) { bubble(send, message) }
            }
        }
        .padding(.horizontal, InspectorMetrics.padding)
    }

    /// A delivered message shows in the transcript as the person's turn or a message from another session.
    private func shown(_ message: SentMessage) -> Bool {
        (controller.transcripts[node] ?? []).suffix(InspectorMetrics.transcriptPage).contains { $0.text.contains(message.text) }
    }

    private func bubble(_ send: ChatSend, _ message: SentMessage) -> some View {
        VStack(alignment: .trailing, spacing: InspectorMetrics.tightGap) {
            HStack(alignment: .top, spacing: InspectorMetrics.tightGap) {
                Text(message.text).haloFont(InspectorStyle.body).foregroundStyle(InspectorStyle.primary)
                Image(systemName: send.reason == nil ? "clock" : "exclamationmark.circle.fill")
                    .foregroundStyle((send.reason == nil ? Tokens.Text.secondary : Tokens.State.error).ink)
            }
            .padding(InspectorMetrics.gap)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(InspectorStyle.fill))
            if let reason = send.reason {
                HStack(spacing: InspectorMetrics.gap) {
                    Text(reason).haloFont(InspectorStyle.caption).foregroundStyle(InspectorStyle.error)
                    Button("Retry") { controller.retry(send) }.buttonStyle(.link)
                    Button("Focus terminal") { controller.send(.focusTerminal(node)) }.buttonStyle(.link)
                        .terminalFocus(node, in: controller.world)
                }
                .haloFont(InspectorStyle.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
