import Foundation
import HaloKit

/// Where each value of the settings table takes effect. Every key a Settings row or button writes has one
/// entry: the module that reads it and the reader there. A key the reader names by a constant uses that
/// constant, so the table and the reader cannot drift apart. The Shortcuts rows are KeyMap's.
public enum SettingReaders {
    public enum Module: String, Sendable { case kit = "HaloKit", runtime = "HaloRuntime", system = "HaloSystem", ui = "HaloUI", app = "HaloApp" }

    public struct Entry: Sendable, Hashable {
        public let key: String
        public let module: Module
        public let reader: String

        init(_ key: String, _ module: Module, _ reader: String) {
            self.key = key
            self.module = module
            self.reader = reader
        }
    }

    /// The key of a button the app runs itself, with no setting of its own.
    public static func performed(_ button: SettingButton) -> String { "button.\(button.rawValue)" }

    /// Every key Settings writes: each row's own value, each button's setting, and each button the app runs.
    public static var writtenKeys: Set<String> {
        let buttons = SettingButton.allCases.map { $0.key ?? performed($0) }
        return Set(SettingsTable.rows.compactMap(\.key) + buttons)
    }

    public static func entry(of key: String) -> Entry? { all.first { $0.key == key } }

    public static let all = general + appearance + notifications + usage + sessions + permissions + privacy + updates + advanced

    static let general = [
        Entry(ShellSettings.openAtLogin, .app, "AppServices: LoginItem.set, for an installed copy"),
        Entry(ShellSettings.keepRunning, .app, "AppDelegate.applicationShouldTerminateAfterLastWindowClosed"),
        Entry(ShellSettings.dockIcon, .app, "AppServices.showDockIcon and ShellSettings.oneWayIn"),
        Entry(ShellSettings.menuBarIcon, .app, "MenuBarExtra(isInserted:) and ShellSettings.oneWayIn"),
        Entry(ShellSettings.openOn, .ui, "ShellSettings.opening, run by Shell.applySettingsAtLaunch"),
        Entry(QuitPlan.warnKey, .ui, "QuitPlan.make, run by AppDelegate.applicationShouldTerminate"),
    ]

    static let appearance = [
        Entry(GraphSettings.background, .ui, "GraphOptions.plainSky and SkyLook.plain"),
        Entry(GraphSettings.glow, .ui, "GraphOptions.glowGain in NodeDrawing.make"),
        Entry(GraphSettings.grain, .ui, "SkyLook.grain in GrainView"),
        Entry(AppearanceSettings.names, .ui, "GraphOptions.curvedNames in SessionDrawing.make"),
        Entry(AppearanceSettings.details, .ui, "GraphOptions.secondLine in Captions.showsSecondLine"),
        Entry(AppearanceSettings.motion, .ui, "GraphOptions.motion in GraphScene.syncLayout"),
        Entry(GraphSettings.lineWeight, .ui, "GraphOptions.lineWeight in LineDrawing.make"),
        Entry(AppearanceSettings.symbols, .ui, "GraphOptions.stateSymbols in AccessDrawing"),
        Entry(AppearanceSettings.textSize, .ui, "GraphOptions.textSize in Captions"),
    ]

    static let notifications = [
        Entry(Permissions.ownerKey, .kit, "Charts.notificationOwnership (chart 8)"),
        Entry(ShellSettings.sound, .system, "UserNotifier.playsSound, set by Shell.applySettings"),
        Entry("notifications.hideCommands", .kit, "Ask.post (chart 2)"),
    ] + NoticeKind.allCases.map { Entry("notifications.\($0.rawValue)", .kit, "Notices.isOn") }

    static let usage = [
        Entry(GraphSettings.showCost, .ui, "Captions.readings"),
        Entry(GraphSettings.costFor, .ui, "Captions.cost, with CostDay for today"),
        Entry(GraphSettings.currency, .ui, "GraphOptions.currency in Captions.money"),
        Entry("usage.warn80", .kit, "UsageWindow.notify (chart 7)"),
        Entry("usage.warn95", .kit, "UsageWindow.notify (chart 7)"),
        Entry(UsageSummary.paceSetting, .ui, "UsageSummary.make"),
        Entry(DailySummary.key, .runtime, "Chore.armSummary, then DailySummary.post (chart 10)"),
        Entry(GraphSettings.countdown, .ui, "SessionDrawing.make and Captions.firstRun"),
    ]

    static let sessions = [
        Entry(GraphSettings.dormantFor, .ui, "GraphFilter.hides"),
        Entry("sessions.keepHistory", .runtime, "Chore.retention"),
        Entry(GraphSettings.artifacts, .kit, "Files.qualifies, and GraphFilter.hides for none"),
        Entry(GraphSettings.processes, .ui, "GraphFilter.hides"),
        Entry(GraphSettings.connections, .ui, "GraphFilter.hides"),
        Entry("sessions.pullRequestChecks", .runtime, "Readings.reviewsOn"),
        Entry(ResumeAtLaunch.key, .kit, "Park.resumesAlone and Park.forgets (chart 15)"),
        Entry(NewSessionFolder.setting, .kit, "NewSessions.folder, for Intent.start with no folder, and NewSessionFolder.suggested"),
    ]

    static let permissions = [
        Entry("permissions.answerInHalo", .kit, "Ask.handsOff (chart 2)"),
        Entry(Asks.offerAlways, .kit, "Ask.keepsRule (chart 2) and AskRow.offersAlways"),
        Entry("permissions.riskRules", .kit, "Risk.classify in Derive.blocked"),
    ]

    static let privacy = [
        Entry("privacy.eraseHistory", .runtime, "Chore.erase and Journal.eraseHistory"),
        Entry(performed(.exportDiagnostics), .app, "Shell.exportDiagnostics with Diagnostics.report"),
    ]

    static let updates = [
        Entry(ShellSettings.install, .app, "AppServices.followUpdates with ShellSettings.updates"),
        Entry(ShellSettings.checkNow, .app, "AppServices.react with SeenSettings.fresh"),
    ]

    static let advanced = [
        Entry(ShellSettings.port, .app, "AppServices.followAddress with ShellSettings.hookPort, at the next launch"),
        Entry(ShellSettings.newToken, .app, "AppServices.followAddress with AppConfig.renew, at the next launch"),
        Entry(performed(.runSetup), .app, "Shell.press: the onboarding at step 1"),
        Entry(Setup.key(ProviderID("claude-code"), "hooks"), .runtime, "SetupWork.apply (chart 13)"),
        Entry(performed(.openDataFolder), .app, "Shell.press: the data folder in Finder"),
        Entry(HistoryTape.debugKey, .ui, "TapeRecorder.noteUnknown"),
        Entry(GraphSettings.performanceOverlay, .ui, "GraphScene.showOverlay"),
    ]
}
