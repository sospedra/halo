#if DEBUG
import AppKit
import HaloKit
import HaloUI
import XCTest

/// § Settings: ten panes, every row of the table with its default, and every value sent as `Intent.set`.
@MainActor final class SettingsTests: XCTestCase {
    /// Each row of the spec's Settings table, by pane: the setting key and its default, or nil for a row with no value.
    static let table: [SettingsPane: [(String, SettingValue?)]] = [
        .general: [
            ("general.openAtLogin", .bool(true)), ("general.keepRunning", .bool(true)), ("general.dockIcon", .bool(true)),
            ("general.menuBarIcon", .bool(true)), ("general.openOn", .text("graph")), ("general.warnBeforeQuit", .bool(true)),
        ],
        .appearance: [
            ("appearance.background", .text("mesh")), ("appearance.glow", .number(0.45)), ("appearance.grain", .number(0.3)),
            ("appearance.names", .text("straight")), ("appearance.details", .text("hover")), ("appearance.motion", .text("still")),
            ("appearance.lineWeight", .bool(true)), ("appearance.symbols", .bool(true)), ("appearance.textSize", .number(1)),
        ],
        .notifications: [
            ("notifications.owner", .text("ask")), ("notifications.needsYou", .bool(true)), ("notifications.turnFinished", .bool(true)),
            ("notifications.error", .bool(true)), ("notifications.usage", .bool(true)), ("notifications.deliveryFailed", .bool(true)),
            ("notifications.processFailed", .bool(false)), ("notifications.sound", .bool(true)),
            ("notifications.hideCommands", .bool(false)), ("notifications.muted", nil),
        ],
        .usage: [
            ("usage.showCost", .bool(true)), ("usage.costFor", .text("today")), ("usage.currency", .text("USD")),
            ("usage.warn80", .bool(true)), ("usage.warn95", .bool(true)), ("usage.showPace", .bool(true)),
            ("usage.dailySummary", .text("18:00")), ("usage.countdown", .bool(true)),
        ],
        .sessions: [
            ("sessions.dormantFor", .text("never")), ("sessions.keepHistory", .number(30)), ("sessions.artifacts", .text("documents")),
            ("sessions.processes", .text("listening")), ("sessions.connections", .bool(true)), ("sessions.pullRequestChecks", .bool(true)),
            ("sessions.folder", .text("")), ("sessions.resumeAtLaunch", .text("ask")), ("sessions.hidden", nil),
        ],
        .permissions: [
            ("permissions.answerInHalo", .bool(true)), ("permissions.offerAlways", .bool(true)),
            ("permissions.builtInRules", nil), ("permissions.riskRules", .text("")),
        ],
        .privacy: [("privacy.statement", nil), ("privacy.data", nil)],
        .updates: [("updates.install", .text("auto")), ("updates.check", nil)],
        .advanced: [
            ("advanced.port", .number(4256)), ("advanced.token", nil), ("advanced.setup", nil), ("advanced.data", nil),
            ("advanced.debugUnknown", .bool(false)), ("advanced.performanceOverlay", .bool(false)),
        ],
    ]

    func test_settingsHasTenPanesWithEveryRow() throws {
        XCTAssertEqual(SettingsPane.allCases.map(\.title), [
            "General", "Appearance", "Notifications", "Usage & Cost", "Sessions",
            "Permissions", "Shortcuts", "Privacy", "Updates", "Advanced",
        ])
        for (pane, rows) in Self.table {
            for (id, fallback) in rows {
                let row = try XCTUnwrap(SettingsTable.row(id), "no row \(id)")
                XCTAssertEqual(row.pane, pane, id)
                XCTAssertEqual(row.fallback, fallback, id)
            }
        }
        let keyRows = (1...23).map { "K\($0)" } + ["K30"] + (24...29).map { "K\($0)" }
        XCTAssertEqual(SettingsTable.rows(of: .shortcuts).compactMap(\.keyRow), keyRows, "a recorder per K row")
        XCTAssertTrue(SettingsTable.rows(of: .shortcuts).contains { $0.control == .resetKeys })
        let buttons = Set(SettingsTable.rows.flatMap(\.buttons))
        XCTAssertEqual(buttons, Set(SettingButton.allCases), "Erase, Export, Check now, New token, Run setup, Remove hooks, Open folder")
        let listed = Set(Self.table.values.flatMap { $0.map(\.0) })
        let rest = SettingsTable.rows.filter { !listed.contains($0.id) && $0.pane != .shortcuts }.map(\.id)
        XCTAssertEqual(rest, ["appearance.reduceMotion"], "only the board's Motion and transparency row is extra")
    }

    func test_everyValueReachesTheCoreAsIntentSet() throws {
        let store = SettingsStore()
        var sent: [Intent] = []
        store.send = { sent.append($0) }
        store.show(try Scenes.world("busy"))
        for row in SettingsTable.rows where row.key != nil {
            let before = sent.count
            change(row, in: store)
            XCTAssertEqual(sent.count, before + 1, row.id)
            guard case .set(let setting) = sent.last else { return XCTFail("no set for \(row.id)") }
            XCTAssertEqual(setting.key, row.id)
            XCTAssertNotEqual(setting.value, row.fallback, "\(row.id) changed")
            XCTAssertEqual(store.value(of: row), setting.value, "\(row.id) shows at once")
        }
    }

    /// There is one update feed. Updates holds Install updates and Check for updates, and a channel that an
    /// older build stored changes nothing.
    func test_updateSettingsHaveNoChannel() {
        XCTAssertEqual(SettingsTable.rows(of: .updates, matching: "").map(\.id), ["updates.install", "updates.check"])
        XCTAssertNil(SettingsTable.row("updates.channel"))
        XCTAssertTrue(SettingsTable.rows(of: .updates, matching: "channel").isEmpty)
        XCTAssertTrue(SettingsTable.rows(of: .updates, matching: "beta").isEmpty)
        XCTAssertFalse(SettingReaders.all.contains { $0.key == "updates.channel" })

        let stored: [String: SettingValue] = ["updates.channel": .text("beta")]
        XCTAssertEqual(ShellSettings.updates(stored), ShellSettings.updates([:]))
        XCTAssertEqual(ShellSettings.updates(stored), .init(automatic: true))
        XCTAssertEqual(ShellSettings.updates(["updates.install": .text("ask")]), .init(automatic: false))
    }

    /// Advanced › Port names the release port until config.json names the port of this run.
    func test_defaultPortsAre4256And4257() throws {
        let row = try XCTUnwrap(SettingsTable.row("advanced.port"))
        XCTAssertEqual(row.fallback, .number(4256))
        XCTAssertEqual(SettingsStore().number(row), 4256)
    }

    /// Round 1, item 3: Sessions › Hidden lists every hidden session and project, each with Unhide,
    /// and one plain line when nothing is hidden.
    func test_settingsListsHiddenItemsAndUnhides() throws {
        let row = try XCTUnwrap(SettingsTable.row("sessions.hidden"))
        XCTAssertEqual([row.pane.title, row.section], ["Sessions", "Hidden"])
        XCTAssertEqual(row.control, .hidden)

        var world = try Scenes.world("busy")
        let session = try world.id("web-perf")
        let other = try XCTUnwrap(world.nodes.values.first { $0.kind == .session && $0.project != world.nodes[session]?.project })
        let store = SettingsStore()
        var sent: [Intent] = []
        store.send = { sent.append($0) }
        store.show(world)
        XCTAssertEqual(store.hidden, [])
        store.pane = .sessions
        XCTAssertTrue(try texts(of: store).contains("Nothing is hidden"), "one plain line when nothing is hidden")

        for intent in [Intent.hide(.node(session), true), .hide(.project(other.project), true)] {
            world = apply(intent, to: world, store)
        }
        XCTAssertEqual(store.hidden.map(\.target), [.node(session), .project(other.project)], "sessions, then projects")
        XCTAssertEqual(store.hidden.map(\.title), ["web-perf", "\(PageText.projectName(other.project)) project"])
        let shown = try texts(of: store)
        XCTAssertFalse(shown.contains("Nothing is hidden"))
        XCTAssertTrue(shown.contains("web-perf") && shown.contains("\(PageText.projectName(other.project)) project"))
        XCTAssertEqual(shown.filter { $0 == "Unhide" }.count, 2, "each with Unhide")

        store.unhide(.node(session))
        XCTAssertEqual(sent, [.hide(.node(session), false)])
        XCTAssertEqual(store.hidden.map(\.target), [.project(other.project)], "the row leaves at once")
        world = apply(sent[0], to: world, store)
        XCTAssertFalse(world.isHidden(session))
        XCTAssertEqual(store.hidden.map(\.target), [.project(other.project)])

        store.unhide(.project(other.project))
        world = apply(try XCTUnwrap(sent.last), to: world, store)
        XCTAssertEqual(world.hidden, [:])
        XCTAssertEqual(store.hidden, [])
    }

    /// The core takes the intent, and the store follows the patch.
    private func apply(_ intent: Intent, to world: World, _ store: SettingsStore) -> World {
        let event = Event(id: EventID(UUID().uuidString), at: world.at, provider: ProviderID("halo"), subject: NodeID("halo/core"),
                          kind: .intent(intent, from: SurfaceID("window")))
        let (next, effects) = reduce(world, event)
        for case .publish(let patch) in effects { store.apply(patch, to: next) }
        return next
    }

    /// Every word the Settings window shows to VoiceOver on its current pane.
    private func texts(of store: SettingsStore) throws -> [String] {
        let size = SettingsMetrics.window
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: size))
        let screen = ScreenAudit("settings", backdrop: Backdrop(size: size, sky: sky), content: SettingsView(store: store))
        return screen.elements.map(\.name).filter { !$0.isEmpty }
    }

    /// Advanced › Port shows the port config.json names: not the table's default, not an older copy in the World.
    /// A port the person types shows at once.
    func test_settingsShowsTheConfiguredPort() throws {
        let store = SettingsStore()
        var sent: [Intent] = []
        store.send = { sent.append($0) }
        let row = try XCTUnwrap(SettingsTable.row("advanced.port"))
        var world = try Scenes.world("busy")
        store.configured = [row.id: .number(47812)]

        store.show(world)
        XCTAssertEqual(store.value(of: row), .number(47812))
        XCTAssertEqual(store.number(row), 47812)

        world.settings[row.id] = .number(47999)
        store.show(world)
        var patch = WorldPatch(at: world.at)
        patch.settings = [row.id: .number(47999)]
        store.apply(patch, to: world)
        XCTAssertEqual(store.number(row), 47812, "the World's copy from an older run does not hide the real port")

        store.set(row.id, .number(48000))
        XCTAssertEqual(store.number(row), 48000)
        XCTAssertEqual(sent.last, .set(Setting(key: row.id, value: .number(48000))))
    }

    /// Changes a row the way its control does.
    private func change(_ row: SettingRow, in store: SettingsStore) {
        switch row.control {
        case .toggle: store.bool(row).wrappedValue.toggle()
        case .segments(let options), .menu(let options):
            store.choice(row).wrappedValue = options.map(\.value).first { $0 != row.fallback } ?? .text("other")
        case .time: store.choice(row).wrappedValue = .text("off")
        case .folder, .patterns: store.text(row).wrappedValue = "/Users/dev/code"
        default: store.set(row.id, .number(store.number(row) + 1))
        }
    }

    func test_shortcutsPaneFlagsAClashAndResetAllPutsTheTableBack() throws {
        let store = SettingsStore()
        var sent: [Intent] = []
        store.send = { sent.append($0) }
        store.bind(try XCTUnwrap(KeyChord("⌘1")), to: .search)
        XCTAssertEqual(store.keyMap.conflicts(of: .search), [.graph])
        XCTAssertEqual(store.keyMap.conflicts(of: .graph), [.search])
        let rows = ShortcutSheetModel.groups(store.keyMap).flatMap(\.rows)
        XCTAssertEqual(rows.filter(\.conflicted).map(\.id), ["K1", "K20"])
        store.bind(try XCTUnwrap(KeyChord("Space")), to: .play)
        XCTAssertTrue(store.keyMap.conflicts(of: .play).isEmpty, "Space acts in History for play and in Graph for Quick Look")
        store.resetShortcuts()
        XCTAssertEqual(store.keyMap, KeyMap.standard)
        XCTAssertEqual(sent.last, .set(Setting(key: "shortcuts.search", value: .text("⌘K"))))
    }

    func test_recorderTakesOneKeyAndEscapeCancels() throws {
        let recorder = RecorderView()
        var recorded: [KeyChord] = []
        recorder.onChord = { recorded.append($0) }
        XCTAssertFalse(recorder.capture(try XCTUnwrap(keyEvent("p", code: 35, [.control, .option]))), "not recording yet")
        recorder.start()
        XCTAssertTrue(recorder.capture(try XCTUnwrap(keyEvent("p", code: 35, [.control, .option]))))
        XCTAssertFalse(recorder.isRecording)
        recorder.start()
        XCTAssertTrue(recorder.capture(try XCTUnwrap(keyEvent("\u{1B}", code: 53))))
        XCTAssertEqual(recorded.map(\.text), ["⌃⌥P"])
    }

    func test_searchFindsRowsInEveryPane() {
        let store = SettingsStore()
        store.query = "port"
        XCTAssertTrue(store.panes.contains(.advanced))
        XCTAssertTrue(SettingsTable.rows(of: .advanced, matching: "port").contains { $0.id == "advanced.port" })
        store.query = "glow"
        XCTAssertEqual(store.panes, [.appearance])
        store.query = "copy name"
        XCTAssertEqual(store.panes, [.shortcuts])
        store.query = ""
        XCTAssertEqual(store.panes.count, 10)
    }

    func test_storeFollowsTheWorldAndShowsTheOwnerCallout() throws {
        var world = try Scenes.world("busy")
        let webPerf = try world.id("web-perf")
        world.muted = [.node(webPerf), .project(ProjectID("/Users/dev/code/meridian"))]
        world.notices[ProviderID("claude-code")] = "agentOwns"
        let store = SettingsStore()
        var sent: [Intent] = []
        store.send = { sent.append($0) }
        store.show(world)
        XCTAssertEqual(store.muted.map(\.title), ["meridian", "web-perf"])
        XCTAssertTrue(store.agentOwnsNotices)
        var patch = WorldPatch(at: world.at)
        patch.settings = ["usage.warn80": .bool(false), "shortcuts.copy": .text("⌥⌘C")]
        world.notices[ProviderID("claude-code")] = "haloOwns"
        store.apply(patch, to: world)
        XCTAssertEqual(store.value(of: try XCTUnwrap(SettingsTable.row("usage.warn80"))), .bool(false))
        XCTAssertEqual(store.keyMap.label(.copy), "⌥⌘C")
        XCTAssertFalse(store.agentOwnsNotices)
        store.unmute(.node(webPerf))
        XCTAssertEqual(sent, [.mute(.node(webPerf), false)])
    }

    func test_buttonsSendTheirIntentOrAskTheApp() {
        let store = SettingsStore()
        var sent: [Intent] = []
        var asked: [SettingButton] = []
        store.send = { sent.append($0) }
        store.perform = { asked.append($0) }
        store.clock = { Date(timeIntervalSince1970: 1_000) }
        for button in SettingButton.allCases { store.press(button) }
        XCTAssertEqual(asked, [.exportDiagnostics, .runSetup, .openDataFolder])
        XCTAssertTrue(sent.contains(.set(Setting(key: "updates.checkNow", value: .number(1_000)))))
        XCTAssertTrue(sent.contains(.set(Setting(key: "setup.claude-code/hooks", value: .bool(false)))))
        XCTAssertEqual(sent.count, 4)
        store.clock = { Date(timeIntervalSince1970: 2_000) }
        store.press(.checkNow)
        XCTAssertEqual(sent.last, .set(Setting(key: "updates.checkNow", value: .number(2_000))), "each press is a new value")
    }
}

extension SettingRow {
    var keyRow: String? {
        guard case .keys(let id) = control else { return nil }
        return id
    }

    var buttons: [SettingButton] {
        guard case .buttons(let buttons) = control else { return [] }
        return buttons
    }
}
#endif
