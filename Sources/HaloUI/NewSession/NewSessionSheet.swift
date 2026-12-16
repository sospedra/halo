import AppKit
import HaloKit
import SwiftUI

/// The new session sheet over the window, while chart 12 holds it open. A click beside it closes it, as beside
/// every overlay. The draft waits for the next open.
public struct NewSessionOverlay: View {
    let model: ShellModel
    let controller: NewSessionController
    let close: @MainActor () -> Void

    /// `close` closes the sheet as esc does.
    public init(model: ShellModel, controller: NewSessionController, close: @escaping @MainActor () -> Void) {
        self.model = model
        self.controller = controller
        self.close = close
    }

    public var body: some View {
        if model.ui.overlay == .newSession {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityHidden(true)
                .overlay(alignment: .top) {
                    NewSessionSheet(controller: controller, close: close).padding(.top, Metrics.NewSession.top)
                }
        }
    }
}

/// Folder, an optional name, the prompt and Start. ↩ in the prompt starts and ⇧↩ adds a line, as in the composer.
/// Start shows only when an agent can start a session.
public struct NewSessionSheet: View {
    enum Field { case name, prompt }

    let controller: NewSessionController
    let close: @MainActor () -> Void
    @Environment(\.keyMap) private var keyMap
    @FocusState private var focused: Field?

    public init(controller: NewSessionController, close: @escaping @MainActor () -> Void) {
        self.controller = controller
        self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.NewSession.spacing) {
            Text("New session")
                .haloFont(.ui(TypeScale.title, .semibold))
                .foregroundStyle(Tokens.Text.primary.ink)
                .accessibilityAddTraits(.isHeader)
            FolderField(folder: controller.form.folder) { controller.set(\.folder, $0) }
            nameField
            promptField
            NewSessionStatusLine(offersStart: controller.offersStart, status: controller.status)
            buttons
        }
        .padding(Metrics.NewSession.padding)
        .frame(width: Metrics.NewSession.width)
        .haloGlass(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onAppear { focused = .prompt }
    }

    private var nameField: some View {
        TextField("Name, optional", text: binding(\.name))
            .newSessionField()
            .focused($focused, equals: .name)
            .onSubmit { focused = .prompt }
            .accessibilityLabel("Session name, optional")
    }

    private var promptField: some View {
        TextField("Prompt", text: binding(\.prompt), axis: .vertical)
            .lineLimit(Metrics.NewSession.promptLines)
            .newSessionField()
            .focused($focused, equals: .prompt)
            .onKeyPress(.return, phases: .down) { press in
                guard !press.modifiers.contains(.shift), !press.modifiers.contains(.command) else { return .ignored }
                controller.start()
                return .handled
            }
            .accessibilityLabel("Prompt for the new session")
    }

    private var buttons: some View {
        HStack(spacing: Metrics.Card.buttonSpacing) {
            Spacer(minLength: 0)
            SheetControl(title: "Cancel", help: keyMap.tooltip(.close, title: "Cancel"), action: close)
            if controller.offersStart {
                SheetControl(title: "Start", primary: true, help: "Start (\(KeyNames.enter))") { controller.start() }
                    .disabled(!controller.canStart)
            }
        }
    }

    private func binding(_ field: WritableKeyPath<NewSessionForm, String>) -> Binding<String> {
        Binding(get: { controller.form[keyPath: field] }, set: { controller.set(field, $0) })
    }
}

/// The folder the session starts in, and Choose… to pick another one.
struct FolderField: View {
    let folder: String
    let choose: @MainActor (String) -> Void

    private var shown: String {
        folder.isEmpty ? "Choose a folder" : (folder as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        HStack(spacing: Metrics.NewSession.fieldPadding) {
            Image(systemName: "folder").foregroundStyle(Tokens.Text.secondary.ink).accessibilityHidden(true)
            Text(shown)
                .haloFont(.mono(TypeScale.body, .regular))
                .foregroundStyle((folder.isEmpty ? Tokens.Text.tertiary : Tokens.Text.primary).ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityLabel("Folder: \(shown)")
            Spacer(minLength: Metrics.NewSession.fieldPadding)
            SheetControl(title: "Choose…", help: "Choose the folder of the new session") {
                if let path = FolderPicker.choose(from: folder) { choose(path) }
            }
        }
        .padding(.leading, Metrics.NewSession.fieldPadding)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Tokens.NewSession.field.color))
    }
}

/// What the last Start got back, with a symbol, so it never rests on color alone (A1).
struct NewSessionStatusLine: View {
    let offersStart: Bool
    let status: NewSessionStatus

    var body: some View {
        if !offersStart {
            line("info.circle", "No agent can start a session now.", Tokens.Text.secondary)
        } else {
            switch status {
            case .editing: EmptyView()
            case .starting:
                HStack(spacing: Metrics.NewSession.fieldPadding) {
                    ProgressView().controlSize(.small)
                    Text("Starting…").haloFont(.ui(TypeScale.caption, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
                }
            case .refused(let reason): line("exclamationmark.circle.fill", reason, Tokens.NewSession.refused)
            case .unsupported: line("exclamationmark.circle.fill", "The agent cannot start a session.", Tokens.NewSession.refused)
            }
        }
    }

    private func line(_ symbol: String, _ text: String, _ tone: Tone) -> some View {
        Label(text, systemImage: symbol)
            .haloFont(.ui(TypeScale.caption, .regular))
            .foregroundStyle(tone.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A capsule button of the sheet: accent for Start, a faint fill for the others.
struct SheetControl: View {
    let title: String
    var primary = false
    let help: String
    let action: @MainActor () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .haloFont(.ui(TypeScale.body, .semibold))
                .foregroundStyle(Tokens.Text.primary.ink)
                .padding(.horizontal, Metrics.NewSession.buttonPadding)
                .frame(minWidth: Metrics.hitArea, minHeight: Metrics.hitArea)
                .background(Capsule().fill((primary ? Tokens.NewSession.start : Tokens.NewSession.control).color))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : Tokens.NewSession.disabledOpacity)
        .help(help)
    }
}

extension View {
    /// A text field of the sheet, on the composer's fill.
    func newSessionField() -> some View {
        textFieldStyle(.plain)
            .haloFont(.ui(TypeScale.body, .regular))
            .foregroundStyle(Tokens.Text.primary.ink)
            .padding(Metrics.NewSession.fieldPadding)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Tokens.NewSession.field.color))
    }
}

/// Asks for a folder with the standard open panel. Nil when the person cancels.
@MainActor enum FolderPicker {
    static func choose(from folder: String = "") -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if !folder.isEmpty { panel.directoryURL = URL(filePath: folder) }
        guard panel.runModal() == .OK else { return nil }
        return panel.url?.path
    }
}
