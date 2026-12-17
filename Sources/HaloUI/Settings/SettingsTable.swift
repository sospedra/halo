import HaloKit
import SwiftUI

/// The ten panes of Settings, in the order of the sidebar.
public enum SettingsPane: String, CaseIterable, Identifiable, Sendable, Hashable {
    case general, appearance, notifications, usage, sessions, permissions, shortcuts, privacy, updates, advanced

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .notifications: "Notifications"
        case .usage: "Usage & Cost"
        case .sessions: "Sessions"
        case .permissions: "Permissions"
        case .shortcuts: "Shortcuts"
        case .privacy: "Privacy"
        case .updates: "Updates"
        case .advanced: "Advanced"
        }
    }

    public var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "circle.lefthalf.filled"
        case .notifications: "exclamationmark"
        case .usage: "percent"
        case .sessions: "circle.circle"
        case .permissions: "checkmark"
        case .shortcuts: "command"
        case .privacy: "hand.raised.fill"
        case .updates: "arrow.clockwise"
        case .advanced: "ellipsis"
        }
    }

    /// The tile behind the symbol, as on the Settings board.
    public var tint: Tone {
        switch self {
        case .appearance: Tokens.State.working[1]
        case .notifications: Tokens.State.error
        case .usage: Tokens.State.portOpen
        case .sessions, .privacy: Tokens.accent
        case .permissions: Tokens.State.needsYou
        default: Tokens.State.idle
        }
    }
}

/// One choice of a pop-up or a segmented control.
public struct SettingOption: Sendable, Hashable {
    public let value: SettingValue
    public let title: String

    init(_ text: String, _ title: String) {
        value = .text(text)
        self.title = title
    }

    init(number: Double, _ title: String) {
        value = .number(number)
        self.title = title
    }
}

/// A button of a row. Most send an intent. The others act in the app, such as opening a folder.
public enum SettingButton: String, Sendable, Hashable, CaseIterable {
    case checkNow, eraseHistory, exportDiagnostics, newToken, runSetup, removeHooks, openDataFolder

    public var title: String {
        switch self {
        case .checkNow: "Check now"
        case .eraseHistory: "Erase history…"
        case .exportDiagnostics: "Export diagnostics"
        case .newToken: "New token"
        case .runSetup: "Run setup again"
        case .removeHooks: "Remove hooks"
        case .openDataFolder: "Open the data folder"
        }
    }

    /// The setting the button writes. Nil for a button the app runs itself.
    public var key: String? {
        switch self {
        case .checkNow: "updates.checkNow"
        case .eraseHistory: "privacy.eraseHistory"
        case .newToken: "advanced.newToken"
        case .removeHooks: Setup.key(ProviderID("claude-code"), "hooks")
        case .runSetup, .openDataFolder, .exportDiagnostics: nil
        }
    }

    /// The intent the button sends at a moment. An act carries the moment, so each press reaches the core
    /// as a new value, as `halo update` does. Remove hooks turns the hooks step off.
    public func intent(at moment: Date) -> Intent? {
        guard let key else { return nil }
        let value: SettingValue = self == .removeHooks ? .bool(false) : .number(moment.timeIntervalSince1970)
        return .set(Setting(key: key, value: value))
    }

    /// A button that loses data asks first.
    public var confirms: Bool { self == .eraseHistory || self == .removeHooks }
}

/// A slider's range, its step, and the words at its two ends.
public struct SliderSpec: Sendable, Hashable {
    public let range: ClosedRange<Double>
    public var step: Double?
    public let low: String
    public let high: String
}

/// How a row shows and changes its value.
public enum SettingControl: Sendable, Hashable {
    case toggle
    case segments([SettingOption])
    case menu([SettingOption])
    case slider(SliderSpec)
    case time                       // a daily time, such as "18:00", or "off"
    case number                     // the port
    case folder                     // a folder, or "" for the last used one
    case patterns                   // custom risk patterns, one per line
    case statement                  // text only
    case builtInRules               // the risk rules Halo always applies
    case muted                      // the muted nodes and projects, each with Unmute
    case hidden                     // the hidden sessions and projects, each with Unhide
    case buttons([SettingButton])
    case keys(String)               // a recorder per key of a Keyboard row
    case resetKeys
    case accessibilityLink          // opens the system's Accessibility settings
}

/// A control with its default value, as the table below writes a row.
struct Field {
    let control: SettingControl
    var fallback: SettingValue?

    static func toggle(_ on: Bool) -> Field { Field(control: .toggle, fallback: .bool(on)) }
    static func segments(_ options: [SettingOption], _ value: SettingValue) -> Field { Field(control: .segments(options), fallback: value) }
    static func menu(_ options: [SettingOption], _ value: String) -> Field { Field(control: .menu(options), fallback: .text(value)) }
    static func slider(_ spec: SliderSpec, _ value: Double) -> Field { Field(control: .slider(spec), fallback: .number(value)) }
    static func text(_ control: SettingControl, _ value: String) -> Field { Field(control: control, fallback: .text(value)) }
    static func only(_ control: SettingControl) -> Field { Field(control: control) }
}

/// One row of the settings table: where it shows, what it says, and its setting key and default.
public struct SettingRow: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public private(set) var detail: String?
    public let control: SettingControl
    /// The default value. Nil for a row that holds no value of its own.
    public let fallback: SettingValue?
    public private(set) var pane = SettingsPane.general
    public private(set) var section = ""

    /// The setting the row writes with `Intent.set`, such as "general.openAtLogin".
    public var key: String? { fallback == nil ? nil : id }

    init(_ id: String, _ title: String, _ field: Field) {
        (self.id, self.title, control, fallback) = (id, title, field.control, field.fallback)
    }

    func detail(_ text: String) -> SettingRow {
        var next = self
        next.detail = text
        return next
    }

    func placed(_ pane: SettingsPane, _ section: String) -> SettingRow {
        var next = self
        (next.pane, next.section) = (pane, section)
        return next
    }

    /// The row matches a search by its title, its detail, its section or its pane.
    public func matches(_ query: String) -> Bool {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return true }
        return [title, detail ?? "", section, pane.title].contains { $0.localizedCaseInsensitiveContains(wanted) }
    }
}

/// § Settings: every row of the ten panes, with its key and its default.
public enum SettingsTable {
    public static let rows: [SettingRow] = general + appearance + notifications + usage + sessions + permissions
        + shortcuts + privacy + updates + advanced

    public static func rows(of pane: SettingsPane, matching query: String = "") -> [SettingRow] {
        rows.filter { $0.pane == pane && $0.matches(query) }
    }

    /// The panes with a row that matches, for the sidebar while the search field holds text.
    public static func panes(matching query: String) -> [SettingsPane] {
        SettingsPane.allCases.filter { !rows(of: $0, matching: query).isEmpty }
    }

    public static func row(_ id: String) -> SettingRow? { rows.first { $0.id == id } }

    /// The rows of one section of a pane.
    static func section(_ pane: SettingsPane, _ title: String, _ rows: [SettingRow]) -> [SettingRow] {
        rows.map { $0.placed(pane, title) }
    }

    /// The default of every row that holds a value.
    public static var defaults: [String: SettingValue] {
        Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.fallback.map { (row.id, $0) } })
    }

    static let general =
        section(.general, "Startup", [
            SettingRow("general.openAtLogin", "Open at login", .toggle(true)),
            SettingRow("general.keepRunning", "Keep running when the window closes", .toggle(true))
                .detail("The menu bar item and the answers to permission prompts stay"),
        ]) + section(.general, "Dock and menu bar", [
            SettingRow("general.dockIcon", "Show the Dock icon", .toggle(true)),
            SettingRow("general.menuBarIcon", "Show the menu bar icon", .toggle(true)).detail("A drag out of the menu bar turns this off"),
        ]) + section(.general, "Window", [
            SettingRow("general.openOn", "Open on", .segments([.init("graph", "Graph"), .init("history", "History")], .text("graph"))),
        ]) + section(.general, "Quit", [
            SettingRow(QuitPlan.warnKey, "Warn before quitting", .toggle(true)).detail("Only while a session is running"),
        ])

    static let appearance =
        section(.appearance, "Sky", [
            SettingRow("appearance.background", "Background", .menu([.init("mesh", "Mesh of the nodes"), .init("plain", "Plain")], "mesh"))
                .detail("Each session tints the sky around it"),
            SettingRow("appearance.glow", "Glow", .slider(SliderSpec(range: 0...1, low: "Soft", high: "Bright"), 0.45)),
            SettingRow("appearance.grain", "Grain", .slider(SliderSpec(range: 0...1, low: "None", high: "More"), 0.3)),
        ]) + section(.appearance, "Nodes", [
            SettingRow("appearance.names", "Names", .segments([.init("straight", "Straight"), .init("curved", "Curved")], .text("straight"))),
            SettingRow("appearance.details", "Details", .segments([.init("hover", "On hover"), .init("always", "Always")], .text("hover")))
                .detail("Tasks, lines changed and cost under a name"),
            SettingRow("appearance.motion", "Motion", .segments([.init("still", "Still"), .init("lively", "Lively")], .text("still")))
                .detail("Still keeps every node in its place. Lively lets them move"),
            SettingRow("appearance.lineWeight", "Line weight shows traffic", .toggle(true)),
        ]) + section(.appearance, "Accessibility", [
            SettingRow("appearance.symbols", "Show state with symbols too", .toggle(true))
                .detail("Adds ! to errors and a hand to requests, not only color"),
            SettingRow("appearance.textSize", "Text size", .slider(SliderSpec(range: 1...1.3, step: 0.15, low: "A", high: "A"), 1)),
            SettingRow("appearance.reduceMotion", "Motion and transparency", .only(.accessibilityLink))
                .detail("Halo follows Reduce Motion and Reduce Transparency"),
        ])

    static let notices: [(NoticeKind, String, String)] = [
        (.needsYou, "Needs you", "A node enters Needs you. A permission carries its actions"),
        (.turnFinished, "Turn finished", "A turn of 30 s or more ends"),
        (.error, "Error", "A turn fails"),
        (.usage, "Usage", "A plan window reaches 80%, 95% or its limit"),
        (.deliveryFailed, "Delivery failed", "A message to a session is refused or never arrives"),
        (.processFailed, "Process failed", "A process exits with an error"),
    ]

    static let notifications =
        section(.notifications, "Who notifies", [
            SettingRow("notifications.owner", "Owner",
                       .segments([.init("ask", "Ask"), .init("halo", "Halo"), .init("agent", "Claude Code")], .text("ask")))
                .detail("Halo never posts a notice that Claude Code also posts"),
        ]) + section(.notifications, "Notices", notices.map { kind, title, detail in
            SettingRow("notifications.\(kind.rawValue)", title, .toggle(kind != .processFailed)).detail(detail)
        }) + section(.notifications, "Sound and text", [
            SettingRow("notifications.sound", "Sound for Needs you", .toggle(true)),
            SettingRow("notifications.hideCommands", "Hide command text in notices", .toggle(false)),
        ]) + section(.notifications, "Muted", [
            SettingRow("notifications.muted", "Muted nodes and projects", .only(.muted))
                .detail("Mute a node or a project from its menu on the graph"),
        ])

    static let usage =
        section(.usage, "On the graph", [
            SettingRow("usage.showCost", "Show cost per session", .toggle(true)).detail("Under each name, after tasks and lines changed"),
            SettingRow("usage.costFor", "Cost for",
                       .segments([.init("today", "Today"), .init("session", "This session"), .init("all", "All time")], .text("today"))),
            SettingRow("usage.currency", "Currency", .menu([.init("USD", "USD")], "USD")).detail("USD is the only currency in version 1"),
        ]) + section(.usage, "Limits", [
            SettingRow("usage.warn80", "Warn at 80%", .toggle(true)).detail("Of a plan window, such as the 5-hour window"),
            SettingRow("usage.warn95", "Warn at 95%", .toggle(true)),
            SettingRow("usage.showPace", "Show pace on the usage capsule", .toggle(true)).detail("A tick where you would be if you spent evenly"),
            SettingRow("usage.dailySummary", "Daily summary", .text(.time, "18:00")).detail("A notice with the tokens and cost of the day"),
        ]) + section(.usage, "Looping jobs", [
            SettingRow("usage.countdown", "Count down on the ring", .toggle(true)).detail("For sessions that run again on a timer"),
        ])

    static let sessions =
        section(.sessions, "On the graph", [
            SettingRow("sessions.dormantFor", "Show old sessions for",
                       .menu([.init("never", "Never"), .init("1h", "1 hour"), .init("24h", "24 hours"), .init("7d", "7 days"),
                              .init("always", "Always")], "never"))
                .detail("History lists the sessions that left the graph"),
            SettingRow("sessions.artifacts", "Artifacts",
                       .menu([.init("documents", "Documents and shared files"), .init("all", "Every written file"), .init("none", "None")],
                             "documents")),
            SettingRow("sessions.processes", "Processes",
                       .menu([.init("listening", "Only those that listen"), .init("all", "All"), .init("none", "None")], "listening")),
            SettingRow("sessions.connections", "Show connections", .toggle(true)),
            SettingRow("sessions.pullRequestChecks", "Pull request checks through gh", .toggle(true)).detail("Needs gh signed in"),
        ]) + section(.sessions, "History", [
            SettingRow("sessions.keepHistory", "Keep history for",
                       .segments([.init(number: 7, "7 days"), .init(number: 30, "30 days"), .init(number: 90, "90 days")], .number(30))),
        ]) + section(.sessions, "New sessions", [
            SettingRow(NewSessionFolder.setting, "Folder for new sessions", .text(.folder, "")),
        ]) + section(.sessions, "At launch", [
            SettingRow(ResumeAtLaunch.key, "Resume sessions that Halo ended",
                       .segments([.init("ask", "Ask"), .init("always", "Always"), .init("never", "Never")], .text("ask")))
                .detail("Also the sessions that were running before a crash or a restart"),
        ]) + section(.sessions, "Hidden", [
            SettingRow("sessions.hidden", "Hidden sessions and projects", .only(.hidden))
                .detail("Hide a session or a project from its menu on the graph"),
        ])

    static let permissions =
        section(.permissions, "Answers", [
            SettingRow("permissions.answerInHalo", "Answer permission prompts in Halo", .toggle(true))
                .detail("Off: Claude Code shows its own dialog"),
            SettingRow("permissions.offerAlways", "Offer Always allow", .toggle(true)).detail("Never for a risky request"),
        ]) + section(.permissions, "Risk rules", [
            SettingRow("permissions.builtInRules", "Built-in rules", .only(.builtInRules))
                .detail("Halo always applies these. You can add rules, not remove these"),
            SettingRow("permissions.riskRules", "Custom patterns", .text(.patterns, ""))
                .detail("One regular expression per line. A request that matches is risky"),
        ])

    static let shortcuts = KeyGroup.allCases.flatMap { group in
        section(.shortcuts, group.title, KeyRow.all.filter { $0.group == group }.map { row in
            SettingRow("shortcuts.\(row.id)", row.title, .only(.keys(row.id)))
        })
    } + section(.shortcuts, "Reset", [
        SettingRow("shortcuts.reset", "Reset all", .only(.resetKeys)).detail("Every key goes back to the Keyboard table"),
    ])

    static let privacy =
        section(.privacy, "Privacy", [
            SettingRow("privacy.statement", "Nothing leaves this Mac", .only(.statement))
                .detail("Halo reads the files Claude Code already writes. It sends nothing to any server."),
        ]) + section(.privacy, "Data", [
            SettingRow("privacy.data", "History and diagnostics", .only(.buttons([.eraseHistory, .exportDiagnostics])))
                .detail("Diagnostics leave out commands and paths"),
        ])

    static let updates =
        section(.updates, "Updates", [
            SettingRow("updates.install", "Install updates",
                       .segments([.init("auto", "Automatically"), .init("ask", "Ask first")], .text("auto"))),
            SettingRow("updates.check", "Check for updates", .only(.buttons([.checkNow]))),
        ])

    static let advanced =
        section(.advanced, "Hooks", [
            SettingRow("advanced.port", "Port", Field(control: .number, fallback: .number(4256)))
                .detail("The hook server listens on this port of 127.0.0.1"),
            SettingRow("advanced.token", "Token", .only(.buttons([.newToken]))).detail("Every hook URL carries it"),
            SettingRow("advanced.setup", "Setup", .only(.buttons([.runSetup, .removeHooks])))
                .detail("The hooks and the status line in Claude Code"),
            SettingRow("advanced.data", "Data folder", .only(.buttons([.openDataFolder]))).detail("The event log, snapshots and config.json"),
        ]) + section(.advanced, "Debug", [
            SettingRow("advanced.debugUnknown", "Debug view of unknown events", .toggle(false)),
            SettingRow("advanced.performanceOverlay", "Performance overlay", .toggle(false)),
        ])

    /// The rules of § Permissions › Risk that Halo always applies, as the pane lists them.
    public static let builtInRules = [
        "rm with -r or -f", "git push with --force", "git reset --hard", "git clean -f", "sudo", "chmod or chown -R",
        "dd, mkfs, diskutil erase", "a download piped into a shell", "kill -9 -1, killall",
        "SQL with DROP, TRUNCATE, or DELETE with no WHERE", "npm publish, cargo publish, gh release create",
        "terraform apply or destroy", "kubectl delete",
        "a write outside the project folder, under ~/.ssh, ~/.aws or ~/.config, to a .env or a shell startup file",
        "a tool server call whose name holds delete, drop, destroy or purge",
    ]
}
