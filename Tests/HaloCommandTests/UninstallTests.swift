import Foundation
import HaloKit
import XCTest

@testable import halo

final class UninstallTests: XCTestCase {
    /// A sandbox after setup: all three steps applied, the app installed and linked, data in place.
    private func installed() throws -> Rig {
        let rig = try Rig()
        let paths = rig.sandbox.paths
        try rig.sandbox.copy("2f/settings-applied.json", to: paths.claudeSettings)
        try rig.sandbox.copy("2f/config.json", to: paths.config)
        let app = try rig.sandbox.installApp()
        try FileManager.default.createSymbolicLink(at: paths.link, withDestinationURL: app.appending(path: "Contents/Helpers/halo"))
        return rig
    }

    func test_uninstallRevertsTheSetupSteps() throws {
        let rig = try installed()

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try rig.sandbox.settings(), try Fixture.fields("2f/settings-before.json"))
        XCTAssertTrue(rig.captured.out.contains("Removed Halo's hook entries from ~/.claude/settings.json."))
        XCTAssertTrue(rig.captured.out.contains("Restored your status line command."))
        XCTAssertTrue(rig.captured.out.contains("Restored Claude Code's notification settings."))
    }

    func test_uninstallKeepsALinkedSettingsFileALink() throws {
        let rig = try installed()
        let settings = rig.sandbox.paths.claudeSettings
        let dotfile = rig.sandbox.root.appending(path: "dotfiles-settings.json")
        try FileManager.default.moveItem(at: settings, to: dotfile)
        try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: dotfile)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: settings.path), dotfile.path)
        XCTAssertEqual(try rig.sandbox.settings(), try Fixture.fields("2f/settings-before.json"))
    }

    func test_uninstallRemovesTheAppAndTheLinkAndKeepsTheData() throws {
        let rig = try installed()
        let paths = rig.sandbox.paths

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.apps[0].path))
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: paths.link.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.config.path))
        XCTAssertEqual(rig.captured.out.last, "Kept Halo's data in ~/data. Delete that folder to remove it too.")
    }

    func test_uninstallStopsTheLaunchAgentAndTheRunningApp() throws {
        let rig = try installed()
        let app = rig.sandbox.paths.apps[0]

        XCTAssertEqual(rig.run("uninstall"), 0)

        let pattern = "^" + app.appending(path: "Contents/MacOS/Halo").path.replacingOccurrences(of: ".", with: "\\.") + "( |$)"
        XCTAssertEqual(rig.fake.runs, [
            Run(program: URL(filePath: "/bin/launchctl"), arguments: ["bootout", "gui/\(getuid())/me.sospedra.halo.agent"]),
            Run(program: URL(filePath: "/usr/bin/pkill"), arguments: ["-f", pattern]),
        ])
    }

    func test_uninstallAsksTheRunningAppToDropItsLoginItem() throws {
        let rig = try installed()
        let hub = try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(hub.intents, [.set(Setting(key: "general.openAtLogin", value: .bool(false)))])
        XCTAssertEqual(hub.from, [SurfaceID(raw: "cli")])
        XCTAssertTrue(rig.captured.out.contains("Asked Halo to remove its login item."))
    }

    func test_uninstallPurgeAlsoRemovesTheData() throws {
        let rig = try installed()

        XCTAssertEqual(rig.run("uninstall", "--purge"), 0)

        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.sandbox.paths.dataFolder.path))
        XCTAssertEqual(rig.captured.out.last, "Removed ~/data.")
    }

    func test_uninstallLeavesAnotherAppAndAnotherHaloCommand() throws {
        let rig = try Rig()
        let paths = rig.sandbox.paths
        try rig.sandbox.copy("2f/settings-before.json", to: paths.claudeSettings)
        let other = try rig.sandbox.installApp(id: "dev.example.other")
        let elsewhere = rig.sandbox.root.appending(path: "bin/halo")
        try Data().write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: paths.link, withDestinationURL: elsewhere)
        let before = try Data(contentsOf: paths.claudeSettings)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: paths.link.path), elsewhere.path)
        XCTAssertEqual(try Data(contentsOf: paths.claudeSettings), before)
        XCTAssertEqual(rig.fake.runs, [], "no app of Halo's runs, so nothing is stopped")
    }

    func test_uninstallChangesNothingWhenSettingsDoNotParse() throws {
        let rig = try installed()
        try Data("{ not json".utf8).write(to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("uninstall", "--purge"), 1)

        XCTAssertTrue(FileManager.default.fileExists(atPath: rig.sandbox.paths.apps[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rig.sandbox.paths.config.path))
        XCTAssertEqual(rig.fake.runs, [])
    }

    func test_uninstallKeepsAStatusLineSomeoneElseSet() throws {
        let rig = try installed()
        var settings = try rig.sandbox.settings()
        settings["statusLine"] = .object(["type": .string("command"), "command": .string("starship prompt")])
        try rig.sandbox.write(settings, to: rig.sandbox.paths.claudeSettings)

        XCTAssertEqual(rig.run("uninstall"), 0)

        XCTAssertEqual(try rig.sandbox.settings()["statusLine"]?["command"], .string("starship prompt"))
    }
}

final class CommandTests: XCTestCase {
    func test_haloOpensTheWindow() throws {
        let rig = try Rig()

        XCTAssertEqual(rig.run(), 0)
        XCTAssertEqual(rig.fake.runs, [Run(program: URL(filePath: "/usr/bin/open"), arguments: ["-b", "me.sospedra.halo"])])
    }

    func test_haloUpdateAsksTheRunningAppToInstallAnUpdateNow() throws {
        let rig = try Rig()
        let hub = try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("update"), 0)

        let asked = Setting(key: "updates.checkNow", value: .number(rig.fake.now.timeIntervalSince1970))
        XCTAssertEqual(hub.intents, [.set(asked)])
        XCTAssertEqual(hub.from, [SurfaceID(raw: "cli")])
    }

    func test_haloUpdateFailsWhenHaloIsNotRunning() throws {
        let rig = try Rig()

        XCTAssertEqual(rig.run("update"), 1)
        XCTAssertEqual(rig.captured.err, ["Halo is not running. Start it with: halo"])
    }

    func test_haloSetupTurnsTheStepOnInTheApp() throws {
        let rig = try Rig()
        let hub = try rig.serve(try Fixture.world("busy"))

        XCTAssertEqual(rig.run("setup", "hooks"), 0)

        XCTAssertEqual(hub.intents, [.set(Setting(key: "setup.claude-code/hooks", value: .bool(true)))])
    }

    func test_unknownCommandPrintsTheUsage() throws {
        let rig = try Rig()

        XCTAssertEqual(rig.run("setup", "everything"), 2)
        XCTAssertEqual(rig.run("status", "--yaml"), 2)
        XCTAssertEqual(rig.captured.err.filter { $0.hasPrefix("Usage:") }.count, 2)
    }
}
