import AppKit
import HaloKit
import SwiftUI

/// What the person answered the sample request of step 6.
enum SampleAnswer: Equatable {
    case allowed, denied

    /// The answer a decision gives. Pass hands the request back to the terminal, so it answers nothing.
    init?(_ decision: Decision) {
        switch decision {
        case .allow, .allowAlways: self = .allowed
        case .deny: self = .denied
        case .pass: return nil
        }
    }

    var title: String { self == .allowed ? "Allowed" : "Denied" }
    var symbol: String { self == .allowed ? "checkmark.circle.fill" : "xmark.circle.fill" }
    var tone: Tone { self == .allowed ? Tokens.Onboarding.done : Tokens.Onboarding.failed }
    var line: String { self == .allowed ? "Claude Code runs the command." : "Claude Code does not run the command." }
}

/// The sample permission card of step 6: the card of a node, on a request that exists only in the sheet.
/// Allow, Deny and their keys answer it, the card shows the answer, and Try again asks again.
/// No answer leaves the sheet: the card takes the intent itself.
struct SampleCard: View {
    let keyMap: KeyMap
    @State private var answer: SampleAnswer?

    var body: some View {
        if let answer {
            SampleResult(answer: answer) { self.answer = nil }
        } else {
            NodeCard(row: SampleRequest.row, now: SampleRequest.now, actions: AskActions(send: take))
                .background(SampleKeys(keyMap: keyMap, press: decide).frame(width: 0, height: 0))
        }
    }

    private func take(_ intent: Intent) {
        guard case .decide(SampleRequest.row.id, let decision) = intent else { return }
        decide(decision)
    }

    private func decide(_ decision: Decision) {
        answer = SampleAnswer(decision)
    }
}

/// Takes the keys of Allow, Allow always and Deny in the window of the sheet while the sample waits,
/// as the person set them. It reads the key event itself, before the window's router and the menus,
/// so the key never reaches a request behind the sheet. It takes no space: a picture of the sheet
/// draws a placeholder for an AppKit view.
struct SampleKeys: NSViewRepresentable {
    let keyMap: KeyMap
    let press: @MainActor (Decision) -> Void

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.keyMap = keyMap
        view.press = press
    }

    static func dismantleNSView(_ view: KeyView, coordinator: ()) {
        view.stop()
    }

    final class KeyView: NSView {
        var keyMap = KeyMap.standard
        var press: @MainActor (Decision) -> Void = { _ in }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.takes(event) == true ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func takes(_ event: NSEvent) -> Bool {
            guard event.window === window, let decision = SampleKeys.decision(of: event, in: keyMap) else { return false }
            press(decision)
            return true
        }
    }

    /// The decision of a key event, when it is one of the three permission keys.
    static func decision(of event: NSEvent, in keyMap: KeyMap) -> Decision? {
        guard let chord = KeyChord(event: event), let command = keyMap.command(for: chord, in: .graph) else { return nil }
        return PermissionKeys.table.first { $0.command == command }?.decision
    }
}

/// The sample card after its answer, with the way back.
struct SampleResult: View {
    let answer: SampleAnswer
    let reset: @MainActor () -> Void
    @Environment(\.onboardingPicture) private var picture

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Card.spacing) {
            Label(answer.title, systemImage: answer.symbol)
                .haloFont(.ui(TypeScale.title, .semibold))
                .foregroundStyle(answer.tone.color)
            Text(answer.line).haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
            CodeBox(text: SampleRequest.row.call.summary, lineLimit: 2)
            Button(action: reset) {
                Text("Try again").underline()
                    .haloFont(.ui(TypeScale.body, .regular))
                    .foregroundStyle(Tokens.accent.color)
                    .frame(minHeight: Metrics.hitArea)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: Metrics.Card.nodeWidth, alignment: .leading)
        .padding(Metrics.Card.padding)
        .modifier(SheetSurface(drawing: picture ? .picture : .live, shape: shape))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(SampleRequest.row.name), \(answer.title)")
    }
}
