import HaloKit
import SwiftUI

/// The full request, pinned under the inspector header: the content per tool, the Risky tag, the hint,
/// and Allow, Always allow, Deny with a message, Deny and stop, and Pass to terminal.
/// A risky request offers no Always allow, and its card shows the full command.
public struct InspectorCard: View {
    let row: AskRow
    let content: AskContent
    let actions: AskActions
    @State private var message = ""

    /// `input` is the request's tool input as JSON, when the World carries it.
    public init(row: AskRow, input: Data? = nil, actions: AskActions) {
        self.row = row
        self.content = AskContent.make(row.call, folder: row.folder, input: input)
        self.actions = actions
    }

    public var body: some View {
        CardClock { now in
            VStack(alignment: .leading, spacing: Metrics.Card.spacing) {
                AskHeader(name: row.name, finish: row.finish, since: row.since, now: now)
                Label(AskText.purpose(row.call, folder: row.folder), systemImage: AskText.symbol(row.call.verb))
                    .haloFont(.ui(TypeScale.body, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
                if let rule = row.rule { RiskyTag(rule: rule) }
                AskContentView(content: content)
                if let hint = row.hint { HintLine(text: hint) }
                answers
                denials
            }
        }
        .askCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.name), \(AskText.purpose(row.call, folder: row.folder))")
    }

    private var answers: some View {
        HStack(spacing: Metrics.Card.buttonSpacing) {
            CardButton(title: PermissionKeys.deny.title, command: .deny) {
                actions.decide(row.id, PermissionClicks.deny(message: message, stop: false))
            }
            if row.offersAlways {
                CardButton(title: PermissionKeys.allowAlways.title, command: .allowAlways) {
                    actions.decide(row.id, PermissionClicks.allowAlways)
                }
            }
            CardButton(title: PermissionKeys.allow.title, command: row.isRisky ? .allowAlways : .allow, primary: true) {
                actions.decide(row.id, PermissionClicks.allow)
            }
        }
    }

    private var denials: some View {
        HStack(spacing: Metrics.Card.buttonSpacing) {
            TextField(AskText.denyMessage, text: $message, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1)
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.primary.ink)
                .padding(.horizontal, Metrics.Card.codePadding)
                .padding(.vertical, (Metrics.hitArea - TypeScale.body) / 2)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Tokens.Card.code.color))
                .accessibilityLabel(AskText.denyMessage)
            Button { actions.decide(row.id, PermissionClicks.deny(message: message, stop: true)) } label: { Text("Deny and stop").hitArea() }
            Button { actions.decide(row.id, PermissionClicks.pass) } label: { Text("Pass to terminal").hitArea() }
        }
        .buttonStyle(.plain)
        .haloFont(.ui(TypeScale.body, .regular))
        .foregroundStyle(Tokens.Text.secondary.ink)
    }
}

/// The content of a request, per tool.
public struct AskContentView: View {
    let content: AskContent
    @State private var opened = false

    public init(content: AskContent) { self.content = content }

    public var body: some View {
        switch content {
        case let .command(command, folder, description): commandView(command, folder, description)
        case let .diff(path, lines, change): diffView(path, lines, change)
        case let .fetch(domain, url): pair(domain, url)
        case let .serverCall(server, tool, arguments): serverView(server + Captions.separator + tool, arguments)
        case let .agent(type, prompt): pair(type ?? "Subagent", prompt.joined(separator: "\n"))
        case let .other(tool, arguments): pair(tool, arguments)
        }
    }

    private func commandView(_ command: String, _ folder: String?, _ description: String?) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Card.tagPadding.horizontal) {
            CodeBox(text: command)
            if let folder { caption(AskText.home(folder), mono: true) }
            if let description { caption(description, mono: false) }
        }
    }

    private func diffView(_ path: String, _ lines: [DiffLine], _ change: LineChange?) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Card.tagPadding.horizontal) {
            caption(AskText.home(path) + (change.map { "  +\($0.added) \(Captions.minus)\($0.removed)" } ?? ""), mono: true)
            if !lines.isEmpty { DiffView(lines: lines) }
        }
    }

    private func serverView(_ title: String, _ arguments: String) -> some View {
        DisclosureGroup(isExpanded: $opened) {
            CodeBox(text: arguments)
        } label: {
            VStack(alignment: .leading, spacing: Metrics.Card.tagPadding.vertical) {
                Text(title).haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
                if !opened { caption(AskContent.folded(arguments), mono: true).lineLimit(1) }
            }
        }
    }

    private func pair(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Card.tagPadding.horizontal) {
            Text(title).haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
            CodeBox(text: body, lineLimit: AskContent.shownLines)
        }
    }

    private func caption(_ text: String, mono: Bool) -> some View {
        Text(text)
            .haloFont(mono ? .mono(TypeScale.caption, .regular) : .ui(TypeScale.caption, .regular))
            .foregroundStyle(Tokens.Text.secondary.ink)
            .textSelection(.enabled)
    }
}

/// A unified diff in mono: added lines green, removed lines red. A long diff shows its first lines and a count of the rest.
struct DiffView: View {
    let lines: [DiffLine]

    var body: some View {
        text
            .haloFont(.mono(TypeScale.caption, .regular))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Metrics.Card.codePadding)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(Tokens.Card.code.color))
    }

    /// One text, one run per line, so the whole diff selects and copies as text.
    private var text: Text {
        let shown = lines.prefix(AskContent.shownLines).map { Text($0.printed).foregroundStyle(tone($0.kind).color) }
        let rest = lines.count - shown.count
        let more = rest > 0 ? [Text("\(rest) more lines").foregroundStyle(Tokens.Text.tertiary.ink)] : []
        return (shown + more).enumerated().reduce(Text(verbatim: "")) { result, item in
            item.offset == 0 ? item.element : result + Text(verbatim: "\n") + item.element
        }
    }

    private func tone(_ kind: DiffLine.Kind) -> Tone {
        switch kind {
        case .added: Tokens.Card.added
        case .removed: Tokens.Card.removed
        case .context: Tokens.Text.primary
        case .gap: Tokens.Text.tertiary
        }
    }
}

/// A question or a plan approval: the agent asks it in its terminal. The one button brings that tab to the front.
public struct WaitCard: View {
    let row: WaitRow
    let actions: AskActions

    public init(row: WaitRow, actions: AskActions) {
        self.row = row
        self.actions = actions
    }

    public var body: some View {
        CardClock { now in
            VStack(alignment: .leading, spacing: Metrics.Card.spacing) {
                AskHeader(name: row.name, finish: row.finish, since: row.since, now: now)
                Label(AskText.waitTitle(row.call), systemImage: "questionmark.bubble")
                    .haloFont(.ui(TypeScale.body, .semibold)).foregroundStyle(Tokens.Text.primary.ink)
                if let summary = row.call?.summary, summary != row.call?.tool { CodeBox(text: summary) }
                Text(AskText.waitsInTerminal).haloFont(.ui(TypeScale.body, .regular))
                    .foregroundStyle(Tokens.Text.secondary.ink)
                CardButton(title: AskText.focusTerminal, primary: true) { actions.send(.focusTerminal(row.node)) }
                    .disabled(!row.hasTerminal)
                    .help(row.hasTerminal ? AskText.focusTerminal : TerminalFocus.noTerminal)
            }
        }
        .askCard()
        .accessibilityElement(children: .contain)
    }
}
