import HaloKit
import SwiftUI

/// Step 1: what Halo is. Nothing leaves this Mac.
struct WelcomeStep: View {
    var body: some View {
        VStack(spacing: Metrics.Onboarding.blockGap) {
            Spacer(minLength: 0)
            SpecimenImage(image: Specimens.mark())
                .frame(height: Metrics.Onboarding.markFrame)
            StepHeader(
                title: "Welcome to Halo",
                line: Text("Every Claude Code session on this Mac, in one live sky. Setup takes about a minute, and Halo reads your sessions in the meantime."),
                centered: true
            )
            .frame(maxWidth: Metrics.Onboarding.welcomeWidth)
            Text("Nothing leaves this Mac.")
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.tertiary.ink)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Step 2: the hooks and status line steps, each with a switch and its exact change (chart 13).
struct ConnectStep: View {
    let guide: OnboardingGuide
    @State private var shown: String?
    @State private var hidden: Set<String> = []

    static let uninstall = Text("halo uninstall").font(TextStyle.mono(TypeScale.body, .semibold).font)

    var body: some View {
        let rows = guide.rows
        VStack(alignment: .leading, spacing: Metrics.Onboarding.blockGap) {
            StepHeader(
                title: "Connect Halo to Claude Code",
                line: Text("Halo adds two things to your Claude Code settings. Each one shows its exact change. Remove them at any time with \(Self.uninstall).")
            )
            GroupList {
                ForEach(rows) { row in SetupRowView(row: row, isShown: open(rows) == row.id, toggle: { flip(row, rows) }, guide: guide) }
            }
            if let row = rows.first(where: { $0.id == open(rows) }), let change = row.change { ChangeBox(change: change) }
            Text("Without hooks Halo is read-only. It still shows every session.")
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.secondary.ink)
        }
    }

    /// One change shows at a time. The first step with a change shows until the person hides it.
    private func open(_ rows: [SetupRow]) -> String? {
        shown ?? rows.first { $0.change != nil && !hidden.contains($0.id) }?.id
    }

    private func flip(_ row: SetupRow, _ rows: [SetupRow]) {
        if open(rows) == row.id {
            hidden.insert(row.id)
            shown = nil
        } else {
            shown = row.id
        }
    }
}

/// One setup step: its switch, Show the change, and the reason and Retry after a failure.
struct SetupRowView: View {
    let row: SetupRow
    let isShown: Bool
    let toggle: @MainActor () -> Void
    let guide: OnboardingGuide

    var body: some View {
        GroupRow(symbol: row.symbol, tint: row.tint, title: row.title, line: row.blurb) {
            if row.change != nil {
                Button(action: toggle) {
                    Text(isShown ? "Hide the change" : "Show the change").underline()
                        .haloFont(.ui(TypeScale.body, .regular))
                        .foregroundStyle(Tokens.accent.color)
                }
                .buttonStyle(.plain)
            }
            if let reason = row.reason, row.look == .failed {
                Text(reason).haloFont(.ui(TypeScale.caption, .regular)).foregroundStyle(Tokens.Onboarding.failed.color)
            }
        } trailing: {
            HStack(spacing: Metrics.Onboarding.buttonGap) {
                if row.isWorking { ProgressRing(done: false) }
                if row.look == .failed { SheetButton(title: "Retry") { guide.set(row, on: true) } }
                Toggle(row.title, isOn: Binding(get: { row.isOn }, set: { guide.set(row, on: $0) }))
                    .toggleStyle(SheetSwitch())
                    .disabled(!row.isEnabled)
            }
        }
    }
}

/// The exact change of a setup step, as the provider wrote it. It scrolls when it is long.
struct ChangeBox: View {
    let change: String
    @Environment(\.onboardingPicture) private var picture

    var body: some View {
        Group {
            if picture {
                text.frame(maxHeight: Metrics.Onboarding.changeHeight, alignment: .top).clipped()
            } else {
                ScrollView { text }.frame(maxHeight: Metrics.Onboarding.changeHeight)
            }
        }
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Tokens.Onboarding.code.color))
        .accessibilityLabel("The exact change")
        .accessibilityValue(change)
    }

    private var text: some View {
        Text(change)
            .haloFont(.mono(TypeScale.caption, .regular))
            .foregroundStyle(Tokens.Text.secondary.ink)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Metrics.Onboarding.rowPadding)
    }
}

/// A switch drawn in SwiftUI: accent when on, a faint track when off.
struct SheetSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        return Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill((on ? Tokens.accent : Tokens.Onboarding.control).color)
                .frame(width: Metrics.Onboarding.switchSize.width, height: Metrics.Onboarding.switchSize.height)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(Tokens.Text.primary.color).padding(Metrics.Onboarding.knobInset)
                }
                .opacity(isEnabled ? 1 : Metrics.Onboarding.disabledOpacity)
                .hitArea()
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Step 3: notifications, who notifies (chart 8), Open at login, the menu bar icon and terminal focus.
/// Each row sends its intent when it changes. Allow shows the macOS prompt for notifications.
/// Terminal focus asks nothing here: macOS asks by itself the first time Halo focuses a terminal.
struct PermissionsStep: View {
    let guide: OnboardingGuide

    var body: some View {
        let settings = guide.model.world.settings
        VStack(alignment: .leading, spacing: Metrics.Onboarding.blockGap) {
            StepHeader(title: "Let Halo reach you", line: Text("macOS asks once for each permission. Every choice here is also in Settings."))
            GroupList {
                GroupRow(symbol: "bell.fill", tint: Tokens.Onboarding.notifications, title: "Notifications",
                         line: "When a session needs you, with Allow and Deny on the notification.") {
                    AllowButton(ask: .notifications, guide: guide)
                }
                GroupRow(symbol: "infinity", tint: Tokens.Onboarding.owner, title: "Who notifies",
                         line: "Claude Code also sends notifications. Pick one, so nothing arrives twice.") {
                    OwnerChoice(owner: Permissions.owner(settings)) { guide.set(Permissions.ownerKey, .text($0)) }
                }
                ForEach(SettingSwitch.rows, id: \.key) { row in flag(row) }
                GroupRow(symbol: "apple.terminal", tint: Tokens.Onboarding.terminal, title: "Terminal focus",
                         line: "Brings the terminal of a session to the front. macOS asks once, the first time.") {
                    RowAnswer(text: "Automatic")
                }
            }
            Text("Skip any of these. Halo asks again only when you first use the feature.")
                .haloFont(.ui(TypeScale.body, .regular))
                .foregroundStyle(Tokens.Text.secondary.ink)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await guide.readAnswers() }
        }
    }

    private func flag(_ row: SettingSwitch) -> some View {
        GroupRow(symbol: row.symbol, tint: row.tint, title: row.title, line: row.line) {
            Toggle(row.title, isOn: Binding(get: { guide.model.flag(row.key) }, set: { guide.set(row.key, .bool($0)) }))
                .toggleStyle(SheetSwitch())
        }
    }
}

/// A switch of step 3 over a setting of § Settings › General.
struct SettingSwitch {
    let symbol: String
    let tint: Tone
    let title: String
    let line: String
    let key: String

    static let rows = [
        SettingSwitch(symbol: "power", tint: Tokens.Onboarding.login, title: "Open at login",
             line: "Halo keeps watching after a restart.", key: ShellSettings.openAtLogin),
        SettingSwitch(symbol: "menubar.rectangle", tint: Tokens.Onboarding.menuBar, title: "Menu bar icon",
             line: "Shows what needs you. Drag it out of the menu bar to hide it.", key: ShellSettings.menuBarIcon),
    ]
}

/// The notification owner of chart 8, as the setting `notifications.owner` holds it.
enum Permissions {
    static let ownerKey = "notifications.owner"
    static let halo = "halo"
    static let agent = "agent"

    static func owner(_ settings: [String: SettingValue]) -> String? {
        guard case .text(let owner) = settings[ownerKey] else { return nil }
        return owner
    }
}

/// Halo or Claude Code. Until the person picks one, neither shows as picked.
struct OwnerChoice: View {
    let owner: String?
    let pick: @MainActor (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            segment("Halo", Permissions.halo)
            segment("Claude Code", Permissions.agent)
        }
        .padding(Metrics.Onboarding.lineGap)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Tokens.Onboarding.code.color))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Who notifies")
    }

    private func segment(_ title: String, _ value: String) -> some View {
        let picked = owner == value
        return Button { pick(value) } label: {
            Text(title)
                .haloFont(.ui(TypeScale.body, picked ? .semibold : .regular))
                .foregroundStyle((picked ? Tokens.Text.primary : Tokens.Text.secondary).ink)
                .padding(.horizontal, Metrics.Onboarding.rowPadding)
                .frame(minHeight: Metrics.hitArea)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius - Metrics.Onboarding.lineGap, style: .continuous)
                    .fill((picked ? Tokens.Onboarding.selected : Tokens.Onboarding.unselected).color))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// Allow…, then the answer macOS gave. A denied ask offers the pane of System Settings that turns it on.
struct AllowButton: View {
    let ask: OnboardingAsk
    let guide: OnboardingGuide

    var body: some View {
        switch (guide.grants[ask], guide.asking.contains(ask)) {
        case (_, true): ProgressRing(done: false)
        case (.allowed?, _): RowAnswer(text: "Allowed", symbol: "checkmark.circle.fill", tone: Tokens.Onboarding.done)
        case (.denied?, _): noted("Off in System Settings") { SheetButton(title: "Open System Settings") { guide.openSettings(ask) } }
        case (.unavailable?, _): noted("Not available in this run") { button }
        case (nil, _): button
        }
    }

    private var button: some View {
        SheetButton(title: "Allow…") { Task { await guide.ask(ask) } }
    }

    private func noted(_ note: String, @ViewBuilder button: () -> some View) -> some View {
        VStack(alignment: .trailing, spacing: Metrics.Onboarding.lineGap) {
            button()
            Text(note).haloFont(.ui(TypeScale.caption, .regular)).foregroundStyle(Tokens.Text.secondary.ink)
        }
    }
}

/// A row that needs no control says so in a word, such as Allowed or Automatic.
struct RowAnswer: View {
    let text: String
    var symbol: String?
    var tone = Tokens.Text.secondary

    var body: some View {
        HStack(spacing: Metrics.Onboarding.dotGap) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(text)
        }
        .haloFont(.ui(TypeScale.body, .regular))
        .foregroundStyle(tone.color)
        .accessibilityElement(children: .combine)
    }
}
